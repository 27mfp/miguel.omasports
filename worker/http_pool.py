"""Thread-safe keep-alive HTTPS connection pool using Python stdlib only.

Eliminates double-forking and Connection: close overhead while preserving every
security invariant: strict host allowlisting on initial URL and every redirect
hop, shared TLS context, Content-Length pre-checks, and streaming byte caps.
"""

from __future__ import annotations

import collections
import contextlib
import http.client
import math
import socket
import ssl
import threading
import time
import urllib.parse
import zlib

from worker.security import FETCH_HARD_MAX_BYTES, SecurityError, validate_https_url

MAX_REDIRECTS = 5
MAX_CONNS_PER_HOST = 4
MAX_IDLE_SECONDS = 30.0
DEFAULT_UA = "OmaSports/2.0"
_SENSITIVE_REDIRECT_HEADERS = frozenset({"authorization", "proxy-authorization", "cookie"})


def _origin_key(parsed: urllib.parse.SplitResult) -> tuple[str, str, int]:
    scheme = (parsed.scheme or "").lower()
    host = (parsed.hostname or "").lower()
    default_port = 443 if scheme == "https" else (80 if scheme == "http" else 0)
    port = parsed.port if parsed.port is not None else default_port
    return (scheme, host, port)


class KeepAliveHTTPSPool:
    """Bounded per-host keep-alive HTTPSConnection pool."""

    def __init__(self) -> None:
        self._ctx: ssl.SSLContext | None = None
        self._lock = threading.Lock()
        self._pools: dict[str, collections.deque[tuple[http.client.HTTPSConnection, float]]] = {}
        self._moved: dict[str, str] = {}
        self._closed = False

    def _acquire(self, host: str, timeout: float, *, fresh: bool = False) -> http.client.HTTPSConnection:
        with self._lock:
            if self._closed:
                raise SecurityError("HTTPS pool is closed")
            queue = self._pools.get(host)
            while queue:
                # Newest first; servers and NATs silently drop idle connections.
                conn, released = queue.pop()
                if fresh or time.monotonic() - released > MAX_IDLE_SECONDS:
                    conn.close()
                    continue
                conn.timeout = timeout
                if conn.sock is not None:
                    conn.sock.settimeout(timeout)
                return conn
            if self._ctx is None:
                self._ctx = ssl.create_default_context()
        return http.client.HTTPSConnection(host, 443, timeout=timeout, context=self._ctx)

    def _release(self, host: str, conn: http.client.HTTPSConnection) -> None:
        with self._lock:
            if self._closed:
                conn.close()
                return
            queue = self._pools.setdefault(host, collections.deque())
            if len(queue) < MAX_CONNS_PER_HOST:
                queue.append((conn, time.monotonic()))
                return
        conn.close()

    def close(self) -> None:
        with self._lock:
            self._closed = True
            pools = list(self._pools.values())
            self._pools.clear()
        for queue in pools:
            while queue:
                conn, _ = queue.popleft()
                with contextlib.suppress(OSError):
                    conn.close()

    def _single_hop(
        self,
        parsed: urllib.parse.SplitResult,
        *,
        max_bytes: int,
        timeout: float,
        headers: dict[str, str],
    ) -> tuple[int, dict[str, str], bytes]:
        host = (parsed.hostname or "").lower()
        target = parsed.path or "/"
        if parsed.query:
            target = f"{target}?{parsed.query}"

        # `timeout` bounds the whole hop, not each socket operation: a server that
        # trickles bytes must not hold a worker thread.
        deadline = time.monotonic() + timeout
        for attempt in range(2):
            conn = self._acquire(host, _remaining(deadline), fresh=attempt > 0)
            alarm = None
            try:
                if conn.sock is None:
                    conn.connect()
                # Status line and headers are read inside http.client, line by line.
                alarm = threading.Timer(_remaining(deadline), _cut, (conn,))
                alarm.daemon = True
                alarm.start()
                conn.request("GET", target, headers=headers)
                resp = conn.getresponse()
                resp_headers = {k.lower(): v for k, v in resp.getheaders()}
                raw = self._read_body(conn, resp, resp_headers, max_bytes, deadline)
                alarm.cancel()
                resp.close()
                if resp.will_close or resp_headers.get("connection", "").lower() == "close":
                    conn.close()
                else:
                    self._release(host, conn)
                return resp.status, resp_headers, raw
            except (http.client.RemoteDisconnected, http.client.CannotSendRequest, BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
                conn.close()
                if attempt:
                    raise
            except BaseException:
                conn.close()
                raise
            finally:
                if alarm:
                    alarm.cancel()
        raise OSError("HTTPS request failed")

    @staticmethod
    def _read_body(
        conn: http.client.HTTPSConnection,
        resp: http.client.HTTPResponse,
        resp_headers: dict[str, str],
        max_bytes: int,
        deadline: float,
    ) -> bytes:
        expected: int | None = None
        if resp_headers.get("content-length"):
            try:
                expected = int(resp_headers["content-length"])
            except ValueError:
                raise SecurityError("invalid response Content-Length") from None
            if expected > max_bytes:
                raise SecurityError("response Content-Length exceeds byte limit")
        chunks: list[bytes] = []
        total = 0
        while expected is None or total < expected:
            left = _remaining(deadline)
            if conn.sock is not None:
                conn.sock.settimeout(left)
            chunk = resp.read1(min(65536, max_bytes + 1 - total))
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                raise SecurityError("response exceeded byte limit")
            chunks.append(chunk)
        if expected is not None and total < expected and resp.status != 304:
            raise OSError("response ended early")
        return b"".join(chunks)

    def get(
        self,
        url: str,
        *,
        allowed_hosts: frozenset[str],
        max_bytes: int,
        timeout: float = 12.0,
        user_agent: str = DEFAULT_UA,
        no_cache: bool = False,
        etag: str = "",
        extra_headers: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, str], bytes]:
        if not math.isfinite(timeout) or not (0 < timeout <= 30):
            raise SecurityError("invalid request timeout")
        if max_bytes <= 0 or max_bytes > FETCH_HARD_MAX_BYTES:
            raise SecurityError("invalid response byte limit")

        if extra_headers:
            for key, val in extra_headers.items():
                if any(ord(c) < 32 for c in key + val):
                    raise SecurityError("header contains control characters")

        initial_origin = _origin_key(validate_https_url(url, allowed_hosts))
        # FotMob answers every league and team URL with a permanent redirect to its slug.
        current_url = self._moved.get(url, url)
        parsed = validate_https_url(current_url, allowed_hosts)
        strip_credentials = False
        permanent = True

        deadline = time.monotonic() + timeout
        for _ in range(MAX_REDIRECTS + 1):
            headers: dict[str, str] = {
                "Accept": "*/*",
                "Accept-Encoding": "gzip, deflate",
                "Connection": "keep-alive",
                "User-Agent": user_agent or DEFAULT_UA,
            }
            if no_cache:
                headers["Cache-Control"] = "no-cache"
            if etag:
                headers["If-None-Match"] = etag
            if extra_headers:
                for key, val in extra_headers.items():
                    if strip_credentials and key.lower() in _SENSITIVE_REDIRECT_HEADERS:
                        continue
                    headers[key] = val

            status, resp_headers, raw = self._single_hop(
                parsed, max_bytes=max_bytes, timeout=_remaining(deadline), headers=headers
            )

            if status in (301, 302, 303, 307, 308):
                loc = resp_headers.get("location", "").strip()
                if not loc:
                    raise SecurityError("redirect missing Location header")
                next_url = urllib.parse.urljoin(current_url, loc)
                next_parsed = validate_https_url(next_url, allowed_hosts)
                if _origin_key(next_parsed) != initial_origin:
                    strip_credentials = True
                permanent = permanent and status in (301, 308) and not strip_credentials
                current_url = next_url
                parsed = next_parsed
                continue

            if status >= 400:
                self._moved.pop(url, None)
                raise OSError(f"HTTP {status}")

            if permanent and current_url != url:
                self._moved[url] = current_url

            if status == 304:
                return 304, resp_headers, b""

            encoding = resp_headers.get("content-encoding", "").lower().strip()
            if encoding == "gzip" and raw:
                raw = _bounded_gunzip(raw, max_bytes)
            elif encoding == "deflate" and raw:
                raw = _bounded_inflate(raw, max_bytes)

            return status, resp_headers, raw

        raise SecurityError("too many redirects")


def _cut(conn: http.client.HTTPSConnection) -> None:
    """Wake a read that is past its deadline; the reading thread closes the connection."""
    if conn.sock is not None:
        with contextlib.suppress(OSError):
            socket.socket.shutdown(conn.sock, socket.SHUT_RDWR)


def _remaining(deadline: float) -> float:
    left = deadline - time.monotonic()
    if left <= 0:
        raise TimeoutError("request deadline exceeded")
    return left


def _bounded_gunzip(data: bytes, max_bytes: int) -> bytes:
    decomp = zlib.decompressobj(16 + zlib.MAX_WBITS)
    out = decomp.decompress(data, max_bytes + 1)
    if len(out) > max_bytes or decomp.unconsumed_tail:
        raise SecurityError("decompressed gzip response exceeded byte limit")
    tail = decomp.flush()
    if len(out) + len(tail) > max_bytes:
        raise SecurityError("decompressed gzip response exceeded byte limit")
    return out + tail


def _bounded_inflate(data: bytes, max_bytes: int) -> bytes:
    try:
        decomp = zlib.decompressobj(zlib.MAX_WBITS)
        out = decomp.decompress(data, max_bytes + 1)
    except zlib.error:
        decomp = zlib.decompressobj(-zlib.MAX_WBITS)
        out = decomp.decompress(data, max_bytes + 1)
    if len(out) > max_bytes or decomp.unconsumed_tail:
        raise SecurityError("decompressed deflate response exceeded byte limit")
    tail = decomp.flush()
    if len(out) + len(tail) > max_bytes:
        raise SecurityError("decompressed deflate response exceeded byte limit")
    return out + tail

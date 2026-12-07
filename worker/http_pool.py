"""Thread-safe keep-alive HTTPS connection pool using Python stdlib only.

Eliminates double-forking and Connection: close overhead while preserving every
security invariant: strict host allowlisting on initial URL and every redirect
hop, shared TLS context, Content-Length pre-checks, and streaming byte caps.
"""

from __future__ import annotations

import collections
import contextlib
import gzip
import http.client
import math
import ssl
import threading
import urllib.parse
import zlib

from worker.security import FETCH_HARD_MAX_BYTES, SecurityError, validate_https_url

MAX_REDIRECTS = 5
MAX_CONNS_PER_HOST = 4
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
        self._ctx = ssl.create_default_context()
        self._lock = threading.Lock()
        self._pools: dict[str, collections.deque[http.client.HTTPSConnection]] = {}
        self._closed = False

    def _acquire(self, host: str, timeout: float) -> http.client.HTTPSConnection:
        with self._lock:
            if self._closed:
                raise SecurityError("HTTPS pool is closed")
            queue = self._pools.get(host)
            if queue:
                conn = queue.popleft()
                conn.timeout = timeout
                if conn.sock is not None:
                    conn.sock.settimeout(timeout)
                return conn
        return http.client.HTTPSConnection(host, 443, timeout=timeout, context=self._ctx)

    def _release(self, host: str, conn: http.client.HTTPSConnection) -> None:
        with self._lock:
            if self._closed:
                conn.close()
                return
            queue = self._pools.setdefault(host, collections.deque())
            if len(queue) < MAX_CONNS_PER_HOST:
                queue.append(conn)
                return
        conn.close()

    def close(self) -> None:
        with self._lock:
            self._closed = True
            pools = list(self._pools.values())
            self._pools.clear()
        for queue in pools:
            while queue:
                conn = queue.popleft()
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

        last_err: Exception | None = None
        for attempt in range(2):
            conn = self._acquire(host, timeout)
            keep_alive = False
            try:
                conn.request("GET", target, headers=headers)
                resp = conn.getresponse()
                status = resp.status
                resp_headers = {k.lower(): v for k, v in resp.getheaders()}
                content_length = resp_headers.get("content-length")
                if content_length:
                    try:
                        if int(content_length) > max_bytes:
                            resp.close()
                            raise SecurityError("response Content-Length exceeds byte limit")
                    except ValueError:
                        resp.close()
                        raise SecurityError("invalid response Content-Length") from None

                chunks: list[bytes] = []
                total = 0
                while True:
                    chunk = resp.read(min(65536, max_bytes + 1 - total))
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > max_bytes:
                        resp.close()
                        raise SecurityError("response exceeded byte limit")
                    chunks.append(chunk)

                conn_hdr = resp_headers.get("connection", "").lower()
                keep_alive = (not resp.will_close) and (conn_hdr != "close")
                raw = b"".join(chunks)
                if keep_alive:
                    self._release(host, conn)
                else:
                    conn.close()
                return status, resp_headers, raw
            except (http.client.RemoteDisconnected, http.client.CannotSendRequest, BrokenPipeError, ConnectionResetError) as exc:
                conn.close()
                last_err = exc
                if attempt == 0:
                    continue
                raise
            except Exception:
                conn.close()
                raise
        raise last_err or OSError("HTTPS request failed")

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

        current_url = url
        parsed = validate_https_url(current_url, allowed_hosts)
        initial_origin = _origin_key(parsed)
        strip_credentials = False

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
                parsed, max_bytes=max_bytes, timeout=timeout, headers=headers
            )

            if status in (301, 302, 303, 307, 308):
                loc = resp_headers.get("location", "").strip()
                if not loc:
                    raise SecurityError("redirect missing Location header")
                next_url = urllib.parse.urljoin(current_url, loc)
                next_parsed = validate_https_url(next_url, allowed_hosts)
                if _origin_key(next_parsed) != initial_origin:
                    strip_credentials = True
                current_url = next_url
                parsed = next_parsed
                continue

            if status == 304:
                return 304, resp_headers, b""

            if status >= 400:
                raise OSError(f"HTTP {status}")

            encoding = resp_headers.get("content-encoding", "").lower().strip()
            if encoding == "gzip" and raw:
                raw = _bounded_gunzip(raw, max_bytes)
            elif encoding == "deflate" and raw:
                raw = _bounded_inflate(raw, max_bytes)

            return status, resp_headers, raw

        raise SecurityError("too many redirects")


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


__all__ = ["KeepAliveHTTPSPool", "gzip"]

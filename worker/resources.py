"""Per-URL resource cache shared by every provider.

A round is made of independent resources (one scoreboard day, one league page,
one standings table). Each keeps its last good parsed value in memory and in
SQLite, is refetched only when it can have changed, and falls back to that value
when the provider fails, so an outage never replaces data with an empty round.
"""

from __future__ import annotations

import errno
import hashlib
import json
import re
import socket
import threading
import time
from collections import OrderedDict
from collections.abc import Callable, Iterable
from datetime import datetime
from typing import TYPE_CHECKING, Any

from worker.security import DATA_HOSTS

if TYPE_CHECKING:
    from worker.cache import SportsCache
    from worker.http_pool import KeepAliveHTTPSPool

MAX_MEMORY_RESOURCES = 64
FAILURE_BACKOFF = 60.0
KICKOFF_LEAD = 120.0
OVERDUE_WINDOW = 3 * 3600.0
MAX_EDGE_WAIT = 600.0

_S_MAXAGE_RE = re.compile(r"\bs-maxage=(\d{1,8})\b")

Ttl = Callable[[Any, float], float]


class ProviderUnavailable(RuntimeError):
    """No resource of the round answered and nothing is cached for it."""


class Resource:
    __slots__ = ("as_of", "checked_at", "data", "digest", "etag", "next_at", "stale")

    def __init__(self, data: Any, digest: str, etag: str, checked_at: float) -> None:
        self.data = data
        self.digest = digest
        self.etag = etag
        self.checked_at = checked_at
        self.as_of = checked_at  # when the provider's edge made this copy
        self.next_at = 0.0  # no request can return a newer copy before this
        self.stale = False


def load_json(raw: bytes | str | dict[str, Any], required: str = "") -> dict[str, Any]:
    """Decode a provider object; anything else is a failed fetch, not an empty one."""
    data = raw if isinstance(raw, dict) else json.loads(raw)
    if not isinstance(data, dict) or (required and required not in data):
        raise ValueError("unexpected provider response")
    return data


def dated(matches: Iterable[dict[str, Any]], source: Resource) -> list[dict[str, Any]]:
    """Mark live matches with the time of their score when its source stopped answering."""
    if not source.stale:
        return list(matches)
    return [{**m, "asOf": source.as_of} if m.get("status") == "live" else m for m in matches]


def parse_time(value: Any) -> float | None:
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def schedule_ttl(matches: Iterable[dict[str, Any]], now: float, cap: float = 900.0) -> float:
    """Seconds a schedule can be reused: 0 while something is, or should be, in play."""
    ttl = cap
    for match in matches:
        status = match.get("status")
        if status == "live":
            return 0.0
        if status != "upcoming":
            continue
        start = parse_time(match.get("time"))
        if start is None or start < now - OVERDUE_WINDOW:
            continue
        if start <= now + KICKOFF_LEAD:
            return 0.0
        ttl = min(ttl, start - KICKOFF_LEAD - now)
    return max(60.0, ttl)


def edge_copy(headers: dict[str, str]) -> tuple[float, float]:
    """Age of a shared-cache copy, and how long that cache keeps serving the same one."""
    lifetime = _S_MAXAGE_RE.search(headers.get("cache-control", ""))
    raw_age = headers.get("age", "")
    age = float(raw_age) if raw_age.isascii() and raw_age.isdigit() and len(raw_age) < 9 else 0.0
    return age, min(max(0.0, float(lifetime[1]) - age), MAX_EDGE_WAIT) if lifetime else 0.0


def fixed_ttl(seconds: float) -> Ttl:
    return lambda _data, _now: seconds


class ResourceCache:
    def __init__(self, pool: KeepAliveHTTPSPool, store: SportsCache | None = None) -> None:
        self._pool = pool
        self._store = store
        self._lock = threading.Lock()
        self._entries: OrderedDict[str, Resource] = OrderedDict()
        self._url_locks: dict[str, threading.Lock] = {}
        self._failures: dict[str, float] = {}

    def peek(self, url: str) -> Resource | None:
        """Last good value, without touching the network."""
        with self._lock:
            entry = self._entries.get(url)
            if entry is not None:
                self._entries.move_to_end(url)
                return entry
        row = self._store.get_resource(url) if self._store else None
        if row is None:
            return None
        text, etag, checked_at = row
        try:
            entry = Resource(json.loads(text), _digest(text), etag, checked_at)
        except ValueError:
            return None
        self._remember(url, entry)
        return entry

    def _remember(self, url: str, entry: Resource) -> None:
        with self._lock:
            self._entries[url] = entry
            self._entries.move_to_end(url)
            while len(self._entries) > MAX_MEMORY_RESOURCES:
                self._entries.popitem(last=False)

    def get(
        self,
        url: str,
        parse: Callable[[bytes], Any],
        *,
        ttl: Ttl,
        floor: float,
        force: bool = False,
        max_bytes: int = 2 * 1024 * 1024,
        timeout: float = 10.0,
        allowed_hosts: frozenset[str] = DATA_HOSTS,
        user_agent: str = "",
        extra_headers: dict[str, str] | None = None,
    ) -> Resource | None:
        """Return the resource, or None when it failed and was never fetched before.

        `floor` is the provider's minimum interval; not even `force` goes below it.
        """
        with self._lock:
            url_lock = self._url_locks.setdefault(url, threading.Lock())
        with url_lock:
            entry = self.peek(url)
            now = time.time()
            wait = floor
            backoff = floor
            if not force:
                # A lifetime counts from the fetch; what is left of it now sets the retry pace.
                wait = max(floor, ttl(entry.data, entry.checked_at)) if entry else floor
                backoff = max(floor, min(ttl(entry.data, now) if entry else FAILURE_BACKOFF, FAILURE_BACKOFF))
            if entry:
                wait = max(wait, entry.next_at - entry.checked_at)
            if entry and not entry.stale and 0 <= now - entry.checked_at < wait:
                return entry
            if 0 <= now - self._failures.get(url, 0.0) < backoff:
                return entry
            try:
                status, headers, raw = self._pool.get(
                    url,
                    allowed_hosts=allowed_hosts,
                    max_bytes=max_bytes,
                    timeout=timeout,
                    user_agent=user_agent,
                    etag=entry.etag if entry else "",
                    extra_headers=extra_headers,
                )
                if status == 304 and entry:
                    data, text, digest, etag = entry.data, None, entry.digest, entry.etag
                else:
                    data = parse(raw)
                    if data is None:
                        raise ValueError("unexpected provider response")
                    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
                    digest, etag = _digest(text), headers.get("etag", "")
                    if entry and entry.digest == digest:
                        data = entry.data
                        text = None if entry.etag == etag else text
            except Exception as error:
                # Without a network the provider saw nothing, so retry as soon as asked.
                if not _no_network(error):
                    self._failures[url] = now
                if entry:
                    # Replaced, not mutated: another round may be reading it.
                    stale = Resource(entry.data, entry.digest, entry.etag, entry.checked_at)
                    stale.as_of = entry.as_of
                    stale.stale = True
                    self._remember(url, stale)
                    return stale
                return None
            self._failures.pop(url, None)
            fresh = Resource(data, digest, etag, now)
            age, same_for = edge_copy(headers)
            fresh.as_of, fresh.next_at = now - age, now + same_for
            self._remember(url, fresh)
            if self._store:
                # Dated by the copy, so a restart does not take it for a new one.
                self._store.put_resource(url, text, etag, fresh.as_of)
            return fresh


def _no_network(error: Exception) -> bool:
    return isinstance(error, socket.gaierror) or (
        isinstance(error, OSError) and error.errno in (errno.ENETUNREACH, errno.ENETDOWN, errno.EHOSTUNREACH)
    )


def _digest(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", errors="replace")).hexdigest()[:16]


def round_result(
    body: dict[str, Any],
    parts: dict[str, list[Resource | None]],
    primary: str,
) -> dict[str, Any]:
    """Attach freshness to a round: which parts failed, and how old the primary data is."""
    known = [r for r in parts[primary] if r is not None]
    if not any(r is not None for group in parts.values() for r in group):
        raise ProviderUnavailable("provider unreachable and nothing cached")
    failed = [name for name, group in parts.items() if any(r is None or r.stale for r in group)]
    body["failed"] = failed
    body["stale"] = not known or all(r.stale for r in known)
    body["updatedAt"] = max((r.checked_at for r in known), default=0.0)
    return body

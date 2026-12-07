"""SQLite WAL cache for OmaSports snapshots, match details, and crest index.

Provides:
- Instant (<2 ms) SWR reads of normalized sport snapshots and standings
- Persistent match-detail cache (lineup, momentum, shotmap, stats)
- Indexed crest scan using (mtime_ns, size) to avoid re-hashing 150+ PNGs
  on every shell startup while still re-validating any modified/unindexed file.
"""

from __future__ import annotations

import contextlib
import json
import os
import sqlite3
import stat
import threading
import time
from typing import Any

from worker.security import (
    KEY_RE,
    MAX_CACHE_ENTRIES,
    cache_root_dir,
    canonical_home,
    logos_cache_dir,
    remove_cache_entry,
    validate_cached_crest,
)


class SportsCache:
    """Thread-safe SQLite WAL cache under ~/.cache/omarchy-omasports/cache.sqlite."""

    def __init__(self, db_path: str | None = None) -> None:
        self._lock = threading.Lock()
        if db_path is None:
            fd = cache_root_dir()
            os.close(fd)
            db_path = os.path.join(canonical_home(), ".cache", "omarchy-omasports", "cache.sqlite")
        self._db_path = db_path
        self._conn = sqlite3.connect(self._db_path, timeout=5.0, check_same_thread=False)
        with contextlib.suppress(OSError):
            os.chmod(self._db_path, 0o600)
        self._init_schema()

    def _init_schema(self) -> None:
        with self._lock:
            cur = self._conn.cursor()
            cur.execute("PRAGMA journal_mode=WAL")
            cur.execute("PRAGMA synchronous=NORMAL")
            cur.execute("PRAGMA temp_store=MEMORY")
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS snapshots (
                    sport TEXT PRIMARY KEY,
                    payload_json TEXT NOT NULL,
                    updated_at REAL NOT NULL,
                    etag TEXT NOT NULL DEFAULT ''
                )
                """
            )
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS standings (
                    sport TEXT PRIMARY KEY,
                    payload_json TEXT NOT NULL,
                    updated_at REAL NOT NULL
                )
                """
            )
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS match_details (
                    match_id TEXT PRIMARY KEY,
                    payload_json TEXT NOT NULL,
                    updated_at REAL NOT NULL
                )
                """
            )
            cur.execute(
                """
                CREATE TABLE IF NOT EXISTS crest_index (
                    key TEXT PRIMARY KEY,
                    sha256 TEXT NOT NULL,
                    width INTEGER NOT NULL,
                    height INTEGER NOT NULL,
                    mtime_ns INTEGER NOT NULL,
                    size INTEGER NOT NULL,
                    source TEXT NOT NULL,
                    last_used REAL NOT NULL
                )
                """
            )
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            with contextlib.suppress(sqlite3.Error):
                self._conn.commit()
            with contextlib.suppress(sqlite3.Error):
                self._conn.close()

    # -- Snapshots & Standings ----------------------------------------------

    def get_snapshot(self, sport: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT payload_json, updated_at, etag FROM snapshots WHERE sport = ?",
                (sport,),
            ).fetchone()
        if not row:
            return None
        try:
            payload = json.loads(row[0])
        except json.JSONDecodeError:
            return None
        if not isinstance(payload, dict):
            return None
        payload["cachedAt"] = row[1]
        payload["etag"] = row[2]
        return payload

    def put_snapshot(self, sport: str, payload: dict[str, Any], etag: str = "") -> None:
        encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
        now = time.time()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO snapshots(sport, payload_json, updated_at, etag)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(sport) DO UPDATE SET
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at,
                    etag = excluded.etag
                """,
                (sport, encoded, now, etag),
            )
            self._conn.commit()

    def get_standings(self, sport: str) -> tuple[dict[str, Any], float] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT payload_json, updated_at FROM standings WHERE sport = ?",
                (sport,),
            ).fetchone()
        if not row:
            return None
        try:
            data = json.loads(row[0])
        except json.JSONDecodeError:
            return None
        return (data if isinstance(data, dict) else {}, float(row[1]))

    def put_standings(self, sport: str, standings: dict[str, Any]) -> None:
        encoded = json.dumps(standings, ensure_ascii=False, separators=(",", ":"))
        now = time.time()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO standings(sport, payload_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(sport) DO UPDATE SET
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at
                """,
                (sport, encoded, now),
            )
            self._conn.commit()

    # -- Match Details ------------------------------------------------------

    def get_match_detail(self, match_id: str, max_age_sec: float = 0.0) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT payload_json, updated_at FROM match_details WHERE match_id = ?",
                (match_id,),
            ).fetchone()
        if not row:
            return None
        if max_age_sec > 0 and (time.time() - float(row[1])) > max_age_sec:
            return None
        try:
            data = json.loads(row[0])
        except json.JSONDecodeError:
            return None
        return data if isinstance(data, dict) else None

    def put_match_detail(self, match_id: str, detail: dict[str, Any]) -> None:
        encoded = json.dumps(detail, ensure_ascii=False, separators=(",", ":"))
        now = time.time()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO match_details(match_id, payload_json, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(match_id) DO UPDATE SET
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at
                """,
                (match_id, encoded, now),
            )
            # Keep detail cache bounded to 256 most recent matches.
            self._conn.execute(
                """
                DELETE FROM match_details WHERE match_id NOT IN (
                    SELECT match_id FROM match_details ORDER BY updated_at DESC LIMIT 256
                )
                """
            )
            self._conn.commit()

    # -- Indexed Crest Scan -------------------------------------------------

    def record_crest(self, info: dict[str, Any]) -> None:
        now = time.time()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO crest_index(key, sha256, width, height, mtime_ns, size, source, last_used)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET
                    sha256 = excluded.sha256,
                    width = excluded.width,
                    height = excluded.height,
                    mtime_ns = excluded.mtime_ns,
                    size = excluded.size,
                    source = excluded.source,
                    last_used = excluded.last_used
                """,
                (
                    info["key"],
                    info["sha256"],
                    int(info["width"]),
                    int(info["height"]),
                    int(info["mtime_ns"]),
                    int(info["size"]),
                    str(info["source"]),
                    now,
                ),
            )
            self._conn.commit()

    def scan_crests(self) -> list[str]:
        """Scan ~/.cache/omarchy-omasports/logos using SQLite (mtime_ns, size) index.

        Files whose (mtime_ns, size) match the index AND pass regular-file/uid
        checks are accepted in O(1) stat without re-reading PNG bytes. Any new
        or modified file undergoes full IHDR+CRC32+SHA256 validation.
        """
        with self._lock:
            indexed = {
                row[0]: (int(row[1]), int(row[2]))
                for row in self._conn.execute("SELECT key, mtime_ns, size FROM crest_index").fetchall()
            }

        fd = logos_cache_dir()
        uid = os.getuid()
        valid: list[str] = []
        to_upsert: list[dict[str, Any]] = []
        seen_keys: set[str] = set()
        now = time.time()

        try:
            names = os.listdir(fd)[: MAX_CACHE_ENTRIES * 3]
            for name in names:
                if not name.endswith(".png"):
                    continue
                key = name[:-4]
                if not KEY_RE.fullmatch(key):
                    continue
                seen_keys.add(key)
                try:
                    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                except OSError:
                    continue
                if not stat.S_ISREG(st.st_mode) or st.st_uid != uid:
                    remove_cache_entry(fd, key)
                    continue

                cached = indexed.get(key)
                if cached is not None and cached == (st.st_mtime_ns, st.st_size):
                    # Also ensure companion .meta exists as a regular owned file.
                    try:
                        meta_st = os.stat(key + ".meta", dir_fd=fd, follow_symlinks=False)
                        if stat.S_ISREG(meta_st.st_mode) and meta_st.st_uid == uid:
                            valid.append(key)
                            continue
                    except OSError:
                        pass

                ok, info = validate_cached_crest(fd, key)
                if ok and info is not None:
                    valid.append(key)
                    to_upsert.append(info)
                else:
                    remove_cache_entry(fd, key)
        finally:
            os.close(fd)

        stale_keys = [k for k in indexed if k not in seen_keys]
        if to_upsert or stale_keys:
            with self._lock:
                if to_upsert:
                    self._conn.executemany(
                        """
                        INSERT INTO crest_index(key, sha256, width, height, mtime_ns, size, source, last_used)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(key) DO UPDATE SET
                            sha256 = excluded.sha256,
                            width = excluded.width,
                            height = excluded.height,
                            mtime_ns = excluded.mtime_ns,
                            size = excluded.size,
                            source = excluded.source,
                            last_used = excluded.last_used
                        """,
                        [
                            (
                                item["key"],
                                item["sha256"],
                                int(item["width"]),
                                int(item["height"]),
                                int(item["mtime_ns"]),
                                int(item["size"]),
                                str(item["source"]),
                                now,
                            )
                            for item in to_upsert
                        ],
                    )
                if stale_keys:
                    self._conn.executemany(
                        "DELETE FROM crest_index WHERE key = ?",
                        [(k,) for k in stale_keys],
                    )
                self._conn.commit()

        valid.sort()
        return valid

    def evict_crests(self, days: int) -> int:
        cutoff = max(1, int(days)) * 86400
        now = time.time()
        fd = logos_cache_dir()
        removed: list[str] = []
        uid = os.getuid()
        try:
            for name in os.listdir(fd)[: MAX_CACHE_ENTRIES * 3]:
                if not name.endswith(".png"):
                    continue
                key = name[:-4]
                if not KEY_RE.fullmatch(key):
                    continue
                try:
                    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                except FileNotFoundError:
                    continue
                if not stat.S_ISREG(st.st_mode) or st.st_uid != uid or (now - st.st_mtime) > cutoff:
                    remove_cache_entry(fd, key)
                    removed.append(key)
            os.fsync(fd)
        finally:
            os.close(fd)

        if removed:
            with self._lock:
                self._conn.executemany("DELETE FROM crest_index WHERE key = ?", [(k,) for k in removed])
                self._conn.commit()
        return len(removed)

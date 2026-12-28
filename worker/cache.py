"""SQLite WAL cache for OmaSports snapshots, match details, and crest index.

Provides:
- Instant (<2 ms) SWR reads of normalized sport snapshots
- Persistent last good value of every provider resource (see resources.py)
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
    SecurityError,
    cache_root_dir,
    canonical_home,
    logos_cache_dir,
    remove_cache_entry,
    validate_cached_crest,
)

SCHEMA_VERSION = 3
RESOURCE_MAX_AGE = 7 * 86400


class SportsCache:
    """Thread-safe SQLite WAL cache under ~/.cache/omarchy-omasports/cache.sqlite.

    Everything here can be fetched again, so a damaged database is rebuilt and an
    unusable one is replaced by memory; neither may stop the worker.
    """

    def __init__(self, db_path: str | None = None) -> None:
        self._lock = threading.Lock()
        self._conn = self._open(db_path)

    @classmethod
    def _open(cls, db_path: str | None) -> sqlite3.Connection:
        try:
            if db_path is None:
                os.close(cache_root_dir())
                db_path = os.path.join(canonical_home(), ".cache", "omarchy-omasports", "cache.sqlite")
            try:
                return cls._connect(db_path)
            except sqlite3.OperationalError:
                raise
            except sqlite3.DatabaseError:
                for suffix in ("", "-wal", "-shm"):
                    with contextlib.suppress(FileNotFoundError):
                        os.unlink(db_path + suffix)
                return cls._connect(db_path)
        except (OSError, SecurityError, sqlite3.Error):
            return cls._connect(":memory:")

    @staticmethod
    def _connect(db_path: str) -> sqlite3.Connection:
        conn = sqlite3.connect(db_path, timeout=5.0, check_same_thread=False)
        try:
            if db_path != ":memory:":
                with contextlib.suppress(OSError):
                    os.chmod(db_path, 0o600)
            conn.execute("PRAGMA journal_mode=WAL")
            conn.execute("PRAGMA synchronous=NORMAL")
            conn.execute("PRAGMA temp_store=MEMORY")
            if conn.execute("PRAGMA user_version").fetchone()[0] != SCHEMA_VERSION:
                conn.executescript(
                    f"""
                    DROP TABLE IF EXISTS standings;
                    DROP TABLE IF EXISTS match_details;
                    DROP TABLE IF EXISTS snapshots;
                    CREATE TABLE snapshots (
                        sport TEXT PRIMARY KEY,
                        payload_json TEXT NOT NULL,
                        updated_at REAL NOT NULL
                    );
                    CREATE TABLE IF NOT EXISTS resources (
                        url TEXT PRIMARY KEY,
                        payload_json TEXT NOT NULL,
                        etag TEXT NOT NULL,
                        checked_at REAL NOT NULL
                    );
                    CREATE TABLE IF NOT EXISTS crest_index (
                        key TEXT PRIMARY KEY,
                        sha256 TEXT NOT NULL,
                        width INTEGER NOT NULL,
                        height INTEGER NOT NULL,
                        mtime_ns INTEGER NOT NULL,
                        size INTEGER NOT NULL,
                        source TEXT NOT NULL,
                        last_used REAL NOT NULL
                    );
                    PRAGMA user_version = {SCHEMA_VERSION};
                    """
                )
            conn.execute("DELETE FROM resources WHERE checked_at < ?", (time.time() - RESOURCE_MAX_AGE,))
            conn.commit()
        except BaseException:
            conn.close()
            raise
        return conn

    def close(self) -> None:
        # Bounded: a request thread may be mid-write while the process exits.
        if not self._lock.acquire(timeout=1.0):
            return
        try:
            with contextlib.suppress(sqlite3.Error):
                self._conn.commit()
                self._conn.close()
        finally:
            self._lock.release()

    def _row(self, sql: str, params: tuple[Any, ...]) -> tuple[Any, ...] | None:
        with self._lock, contextlib.suppress(sqlite3.Error):
            row: tuple[Any, ...] | None = self._conn.execute(sql, params).fetchone()
            return row
        return None

    def _write(self, sql: str, params: tuple[Any, ...]) -> None:
        # A full or read-only disk costs persistence, not the round being served.
        with self._lock, contextlib.suppress(sqlite3.Error):
            self._conn.execute(sql, params)
            self._conn.commit()

    # -- Snapshots ----------------------------------------------------------

    def get_snapshot(self, sport: str) -> dict[str, Any] | None:
        row = self._row("SELECT payload_json, updated_at FROM snapshots WHERE sport = ?", (sport,))
        if not row:
            return None
        try:
            payload = json.loads(row[0])
        except json.JSONDecodeError:
            return None
        if not isinstance(payload, dict):
            return None
        payload["updatedAt"] = payload["cachedAt"] = row[1]
        return payload

    def put_snapshot(self, sport: str, payload_json: str | None, updated_at: float) -> None:
        """Store a snapshot, or only its time when `payload_json` is None (unchanged)."""
        if payload_json is None:
            self._write("UPDATE snapshots SET updated_at = ? WHERE sport = ?", (updated_at, sport))
        else:
            self._write("INSERT OR REPLACE INTO snapshots VALUES (?, ?, ?)", (sport, payload_json, updated_at))

    # -- Provider resources -------------------------------------------------

    def get_resource(self, url: str) -> tuple[str, str, float] | None:
        row = self._row("SELECT payload_json, etag, checked_at FROM resources WHERE url = ?", (url,))
        return (str(row[0]), str(row[1]), float(row[2])) if row else None

    def put_resource(self, url: str, payload_json: str | None, etag: str, checked_at: float) -> None:
        """Store a resource, or only its check time when `payload_json` is None."""
        if payload_json is None:
            self._write("UPDATE resources SET checked_at = ? WHERE url = ?", (checked_at, url))
        else:
            self._write("INSERT OR REPLACE INTO resources VALUES (?, ?, ?, ?)", (url, payload_json, etag, checked_at))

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

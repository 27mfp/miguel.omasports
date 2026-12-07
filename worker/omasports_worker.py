#!/usr/bin/python3
"""Persistent NDJSON background worker for OmaSports v2.0.

Architecture:
- 100% Python stdlib, safe under `python3 -I -S`, zero external packages.
- 3-layer orphan protection:
    1) Linux PR_SET_PDEATHSIG(SIGTERM) via ctypes.CDLL(None)
    2) Blocking stdin EOF loop exits cleanly in <1 ms when parent dies
    3) Explicit {"op":"shutdown"} NDJSON command flushes SQLite & closes sockets
- Bounded ThreadPoolExecutor(max_workers=6) + keep-alive HTTPSConnection pool
- SQLite WAL cache (~/.cache/omarchy-omasports/cache.sqlite) for instant SWR
  sport switches (<2 ms) and indexed crest scans (<2 ms).
"""

from __future__ import annotations

import concurrent.futures
import ctypes
import json
import os
import signal
import sys
import threading
import time
from typing import Any

# Under `python3 -I -S`, Python does not add the script's directory to sys.path.
# Add ONLY the verified parent directory of this file so `import worker.*` works
# without trusting CWD or PYTHONPATH.
_PACKAGE_ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
if _PACKAGE_ROOT not in sys.path:
    sys.path.insert(0, _PACKAGE_ROOT)

from worker.cache import SportsCache  # noqa: E402
from worker.http_pool import KeepAliveHTTPSPool  # noqa: E402
from worker.providers.espn import ESPN_SPORTS, fetch_espn_round  # noqa: E402
from worker.providers.f1 import fetch_f1_round  # noqa: E402
from worker.providers.fotmob import fetch_football_detail, fetch_football_round  # noqa: E402
from worker.security import (  # noqa: E402
    CREST_HOSTS,
    CREST_MAX_BYTES,
    KEY_RE,
    SecurityError,
    atomic_write_at,
    crest_meta_bytes,
    export_ics_event,
    launch_external_url,
    logos_cache_dir,
    send_desktop_notification,
    state_read_envelope,
    state_write_payload,
    validate_https_url,
    validate_png,
)

PR_SET_PDEATHSIG = 1
MAX_REQUEST_LINE_BYTES = 512 * 1024


def _arm_parent_death_signal() -> None:
    """Ask the Linux kernel to send SIGTERM if our parent process exits."""
    if sys.platform != "linux":
        return
    try:
        libc = ctypes.CDLL(None)
        libc.prctl(PR_SET_PDEATHSIG, signal.SIGTERM, 0, 0, 0)
    except Exception:
        pass


class WorkerDaemon:
    def __init__(self) -> None:
        self._pool = KeepAliveHTTPSPool()
        self._cache = SportsCache()
        self._executor = concurrent.futures.ThreadPoolExecutor(max_workers=6, thread_name_prefix="omasports")
        self._write_lock = threading.Lock()
        self._shutdown_event = threading.Event()

    def close(self) -> None:
        self._shutdown_event.set()
        self._executor.shutdown(wait=False, cancel_futures=True)
        self._pool.close()
        self._cache.close()

    def _emit(self, payload: dict[str, Any]) -> None:
        line = json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n"
        with self._write_lock:
            try:
                sys.stdout.write(line)
                sys.stdout.flush()
            except BrokenPipeError:
                self._shutdown_event.set()

    def _fetch_and_publish_crest(self, key: str, url: str) -> bool:
        if not KEY_RE.fullmatch(key):
            return False
        validate_https_url(url, CREST_HOSTS)
        _, _, raw = self._pool.get(
            url,
            allowed_hosts=CREST_HOSTS,
            max_bytes=CREST_MAX_BYTES,
            timeout=15.0,
            user_agent="OmaSports/2.0",
        )
        width, height = validate_png(raw)
        digest, meta = crest_meta_bytes(url, raw, width, height)
        fd = logos_cache_dir()
        try:
            atomic_write_at(fd, key + ".png", raw)
            atomic_write_at(fd, key + ".meta", meta)
            st = os.stat(key + ".png", dir_fd=fd, follow_symlinks=False)
        finally:
            os.close(fd)
        self._cache.record_crest(
            {
                "key": key,
                "sha256": digest,
                "width": width,
                "height": height,
                "mtime_ns": st.st_mtime_ns,
                "size": st.st_size,
                "source": url,
            }
        )
        return True

    def _handle_fetch_sport(self, req: dict[str, Any]) -> dict[str, Any]:
        sport = str(req.get("sport") or "football").lower()
        if sport == "football":
            result = fetch_football_round(
                self._pool,
                self._executor,
                league_ids=[str(x) for x in (req.get("leagueIds") or ["47"])],
                team_ids=[str(x) for x in (req.get("teamIds") or [])],
            )
        elif sport in ESPN_SPORTS:
            result = fetch_espn_round(
                self._pool,
                self._executor,
                sport_code=sport,
                include_news=bool(req.get("includeNews", True)),
            )
        elif sport == "f1":
            token = str(req.get("openf1Token") or "") if req.get("openf1TokenEnabled") else ""
            result = fetch_f1_round(self._pool, self._executor, openf1_token=token)
        else:
            raise SecurityError(f"unsupported sport: {sport}")

        result["updatedAt"] = time.time()
        self._cache.put_snapshot(sport, result)
        if result.get("standings"):
            self._cache.put_standings(sport, result["standings"])
        return result

    def _handle_fetch_matchday(self, req: dict[str, Any]) -> dict[str, Any]:
        sports_cfg = req.get("sports")
        if not isinstance(sports_cfg, dict) or not sports_cfg:
            return {"sports": {}, "updatedAt": time.time()}

        futs: dict[str, concurrent.futures.Future[dict[str, Any]]] = {}
        for sport, cfg in list(sports_cfg.items())[:6]:
            if sport not in {"football", "f1", "nba", "nfl", "mlb", "nhl"}:
                continue
            sub_req = dict(cfg) if isinstance(cfg, dict) else {}
            sub_req["sport"] = sport
            sub_req.setdefault("includeNews", False)
            futs[sport] = self._executor.submit(self._handle_fetch_sport, sub_req)

        out: dict[str, Any] = {}
        for sport, fut in futs.items():
            try:
                out[sport] = fut.result()
            except Exception as exc:
                cached = self._cache.get_snapshot(sport)
                if cached:
                    cached["stale"] = True
                    out[sport] = cached
                else:
                    out[sport] = {"sport": sport, "matches": [], "error": type(exc).__name__}
        return {"sports": out, "updatedAt": time.time()}

    def _dispatch(self, req: dict[str, Any]) -> Any:
        op = str(req.get("op") or "")
        if op == "ping":
            return {"pong": True, "pid": os.getpid(), "ts": time.time()}
        if op == "state-read":
            return state_read_envelope()
        if op == "state-write":
            payload = req.get("payload")
            if isinstance(payload, dict):
                payload = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
            if not isinstance(payload, str):
                raise SecurityError("state-write requires payload")
            state_write_payload(payload)
            return {"saved": True}
        if op == "cache-scan":
            return {"keys": self._cache.scan_crests()}
        if op == "cache-evict":
            return {"removed": self._cache.evict_crests(int(req.get("days", 30)))}
        if op == "crest-batch":
            items = req.get("items") or []
            if not isinstance(items, list):
                raise SecurityError("crest-batch requires items list")
            ok_keys: list[str] = []
            failed_keys: list[str] = []

            def run_one(entry: Any) -> tuple[str, bool]:
                if not isinstance(entry, dict):
                    return "", False
                k = str(entry.get("key") or "")
                u = str(entry.get("url") or "")
                try:
                    return k, self._fetch_and_publish_crest(k, u)
                except Exception:
                    return k, False

            futs = [self._executor.submit(run_one, it) for it in items[:64]]
            for fut in futs:
                k, ok = fut.result()
                if k:
                    (ok_keys if ok else failed_keys).append(k)
            return {"ok": ok_keys, "failed": failed_keys}
        if op == "snapshot-get":
            sport = str(req.get("sport") or "football").lower()
            return {"sport": sport, "snapshot": self._cache.get_snapshot(sport)}
        if op == "fetch-sport":
            return self._handle_fetch_sport(req)
        if op == "fetch-matchday":
            return self._handle_fetch_matchday(req)
        if op == "fetch-detail":
            match_id = str(req.get("matchId") or "")
            page_url = str(req.get("pageUrl") or "")
            force = bool(req.get("force", False))
            if match_id and not force:
                cached = self._cache.get_match_detail(match_id, max_age_sec=90.0)
                if cached is not None:
                    return {"matchId": match_id, "bundle": cached, "cached": True}
            bundle = fetch_football_detail(self._pool, page_url)
            if match_id and bundle is not None:
                self._cache.put_match_detail(match_id, bundle)
            return {"matchId": match_id, "bundle": bundle, "cached": False}
        if op == "export-ics":
            path = export_ics_event(
                event_id=str(req.get("eventId") or "match"),
                title=str(req.get("title") or "OmaSports Event"),
                start_iso=str(req.get("startIso") or ""),
                duration_minutes=int(req.get("durationMinutes", 120)),
                location=str(req.get("location") or ""),
                description=str(req.get("description") or ""),
            )
            return {"path": path}
        if op == "open-url":
            launch_external_url(str(req.get("url") or ""))
            return {"opened": True}
        if op == "notify":
            send_desktop_notification(
                str(req.get("title") or "OmaSports"),
                str(req.get("body") or ""),
                str(req.get("urgency") or "normal"),
            )
            return {"sent": True}
        raise SecurityError(f"unsupported op: {op}")

    def _run_request(self, req: dict[str, Any]) -> None:
        req_id = req.get("id")
        try:
            data = self._dispatch(req)
            self._emit({"id": req_id, "ok": True, "data": data})
        except Exception as exc:
            self._emit({"id": req_id, "ok": False, "error": type(exc).__name__, "message": str(exc)})

    def serve_forever(self) -> int:
        # Emit ready event so Service.qml knows the worker is live immediately.
        self._emit({"event": "ready", "pid": os.getpid(), "version": "2.0.0"})
        for raw_line in sys.stdin:
            if self._shutdown_event.is_set():
                break
            if len(raw_line) > MAX_REQUEST_LINE_BYTES:
                self._emit({"id": None, "ok": False, "error": "SecurityError", "message": "request too large"})
                continue
            line = raw_line.strip()
            if not line:
                continue
            try:
                req = json.loads(line)
            except json.JSONDecodeError:
                self._emit({"id": None, "ok": False, "error": "JSONDecodeError", "message": "invalid JSON"})
                continue
            if not isinstance(req, dict):
                self._emit({"id": None, "ok": False, "error": "SecurityError", "message": "request must be object"})
                continue
            if req.get("op") == "shutdown":
                self._emit({"id": req.get("id"), "ok": True, "data": {"shutdown": True}})
                break
            # Fast synchronous ops run inline (<2 ms); network/batch ops fan out on the pool.
            if req.get("op") in {"ping", "state-read", "state-write", "snapshot-get", "cache-scan", "export-ics", "open-url", "notify"}:
                self._run_request(req)
            else:
                self._executor.submit(self._run_request, req)
        return 0


def main() -> int:
    _arm_parent_death_signal()
    daemon = WorkerDaemon()

    def _handle_signal(_signum: int, _frame: Any) -> None:
        daemon.close()
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, _handle_signal)
    signal.signal(signal.SIGINT, _handle_signal)

    try:
        return daemon.serve_forever()
    finally:
        daemon.close()


if __name__ == "__main__":
    raise SystemExit(main())

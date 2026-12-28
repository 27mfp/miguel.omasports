"""Security primitives and descriptor-relative I/O for OmaSports v2.0.

Preserves every invariant from secure_io.py:
- Authenticated passwd-based home resolution (never trusting HOME env)
- Descriptor-relative openat/O_NOFOLLOW/O_CLOEXEC atomic file writes
- Strict HTTPS host allowlists for data and crest fetches
- Full PNG IHDR + CRC32 + dimension validation
- Strict external https:// URL validation for xdg-open and RFC 5545 .ics export
"""

from __future__ import annotations

import contextlib
import hashlib
import json
import os
import pwd
import re
import secrets
import stat
import subprocess
import urllib.parse
import zlib
from collections.abc import Iterable
from datetime import datetime, timedelta, timezone
from typing import Any

STATE_MAX_BYTES = 256 * 1024
FETCH_HARD_MAX_BYTES = 8 * 1024 * 1024
CREST_MAX_BYTES = 512 * 1024
CREST_MAX_DIMENSION = 2048
MAX_CACHE_ENTRIES = 4096
MAX_EXTERNAL_URL_LEN = 2048

DATA_HOSTS = frozenset(
    {
        "www.fotmob.com",
        "site.api.espn.com",
        "api.jolpi.ca",
        "api.openf1.org",
    }
)
CREST_HOSTS = frozenset({"images.fotmob.com", "a.espncdn.com"})
ALLOWED_TOOLS = {
    "notify-send": "/usr/bin/notify-send",
    "xdg-open": "/usr/bin/xdg-open",
}
KEY_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,127}$")
ICS_FILENAME_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}\.ics$")


class SecurityError(RuntimeError):
    """Raised when an I/O, URL, or content boundary check fails."""


def _validate_component(name: str) -> None:
    if not name or name in {".", ".."} or "/" in name or "\x00" in name:
        raise SecurityError("unsafe path component")


def _verify_owned_directory(fd: int) -> None:
    st = os.fstat(fd)
    if not stat.S_ISDIR(st.st_mode):
        raise SecurityError("path component is not a directory")
    if st.st_uid != os.getuid():
        raise SecurityError("directory is not owned by current user")
    if st.st_mode & 0o022:
        raise SecurityError("directory is writable by group or others")


def canonical_home() -> str:
    entry = pwd.getpwuid(os.geteuid())
    path = os.path.abspath(entry.pw_dir)
    if not path or path == "/":
        raise SecurityError("invalid home directory")
    return path


def open_home() -> int:
    path = canonical_home()
    before = os.lstat(path)
    if stat.S_ISLNK(before.st_mode):
        raise SecurityError("home directory must not be a symlink")
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC | os.O_NOFOLLOW)
    try:
        _verify_owned_directory(fd)
    except Exception:
        os.close(fd)
        raise
    return fd


def open_dir_chain(components: Iterable[str], *, create: bool) -> int:
    current = open_home()
    try:
        for component in components:
            _validate_component(component)
            flags = os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC | os.O_NOFOLLOW
            try:
                child = os.open(component, flags, dir_fd=current)
            except FileNotFoundError:
                if not create:
                    raise
                os.mkdir(component, 0o700, dir_fd=current)
                child = os.open(component, flags, dir_fd=current)
            try:
                _verify_owned_directory(child)
            except Exception:
                os.close(child)
                raise
            os.close(current)
            current = child
        return current
    except Exception:
        os.close(current)
        raise


def existing_regular_file(dir_fd: int, name: str) -> os.stat_result | None:
    try:
        st = os.stat(name, dir_fd=dir_fd, follow_symlinks=False)
    except FileNotFoundError:
        return None
    if not stat.S_ISREG(st.st_mode):
        raise SecurityError(f"refusing non-regular file: {name}")
    if st.st_uid != os.getuid():
        raise SecurityError(f"refusing file not owned by current user: {name}")
    return st


def read_file_at(dir_fd: int, name: str, max_bytes: int) -> bytes:
    st = existing_regular_file(dir_fd, name)
    if st is None:
        raise FileNotFoundError(name)
    if st.st_size > max_bytes:
        raise SecurityError(f"file exceeds {max_bytes} byte limit")
    fd = os.open(name, os.O_RDONLY | os.O_CLOEXEC | os.O_NOFOLLOW, dir_fd=dir_fd)
    try:
        chunks: list[bytes] = []
        total = 0
        while True:
            chunk = os.read(fd, min(65536, max_bytes + 1 - total))
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                raise SecurityError(f"file exceeds {max_bytes} byte limit")
            chunks.append(chunk)
        return b"".join(chunks)
    finally:
        os.close(fd)


def atomic_write_at(dir_fd: int, name: str, data: bytes, mode: int = 0o600) -> None:
    _validate_component(name)
    existing_regular_file(dir_fd, name)
    temp = f".{name}.{os.getpid()}.{secrets.token_hex(8)}.tmp"
    fd = os.open(
        temp,
        os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC | os.O_NOFOLLOW,
        mode,
        dir_fd=dir_fd,
    )
    try:
        view = memoryview(data)
        offset = 0
        while offset < len(view):
            offset += os.write(fd, view[offset:])
        os.fsync(fd)
    except Exception:
        with contextlib.suppress(OSError):
            os.unlink(temp, dir_fd=dir_fd)
        raise
    finally:
        os.close(fd)
    try:
        os.replace(temp, name, src_dir_fd=dir_fd, dst_dir_fd=dir_fd)
        os.fsync(dir_fd)
    except Exception:
        with contextlib.suppress(OSError):
            os.unlink(temp, dir_fd=dir_fd)
        raise


def state_dir() -> int:
    return open_dir_chain((".config", "omarchy"), create=True)


def cache_root_dir() -> int:
    return open_dir_chain((".cache", "omarchy-omasports"), create=True)


def logos_cache_dir() -> int:
    return open_dir_chain((".cache", "omarchy-omasports", "logos"), create=True)


def exports_dir() -> int:
    return open_dir_chain((".cache", "omarchy-omasports", "exports"), create=True)


def state_read_envelope() -> dict[str, Any]:
    fd = state_dir()
    try:
        try:
            raw = read_file_at(fd, "sports-favorites.json", STATE_MAX_BYTES)
        except FileNotFoundError:
            raw = b""

        backed_up = False
        decoded = raw.decode("utf-8", errors="replace")
        if raw.strip():
            try:
                parsed = json.loads(decoded)
                if not isinstance(parsed, dict):
                    raise ValueError("state root must be an object")
            except (ValueError, json.JSONDecodeError):
                atomic_write_at(fd, "sports-favorites.json.corrupt", raw)
                backed_up = True

        return {"data": decoded, "backedUp": backed_up, "home": canonical_home()}
    finally:
        os.close(fd)


def state_write_payload(payload: str) -> None:
    raw = payload.encode("utf-8")
    if len(raw) > STATE_MAX_BYTES:
        raise SecurityError("state payload too large")
    parsed = json.loads(payload)
    if not isinstance(parsed, dict):
        raise SecurityError("state root must be a JSON object")
    fd = state_dir()
    try:
        atomic_write_at(fd, "sports-favorites.json", raw)
    finally:
        os.close(fd)


def validate_https_url(url: str, allowed_hosts: frozenset[str]) -> urllib.parse.SplitResult:
    if not isinstance(url, str) or not url or len(url) > MAX_EXTERNAL_URL_LEN:
        raise SecurityError("URL is empty or too long")
    if any(ord(ch) < 32 or ch.isspace() for ch in url):
        raise SecurityError("URL contains control or whitespace characters")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.hostname.lower() not in allowed_hosts:
        raise SecurityError("URL host or scheme is not allowlisted")
    if parsed.username is not None or parsed.password is not None or parsed.port not in (None, 443):
        raise SecurityError("URL credentials or port are not allowed")
    return parsed


def validate_external_https_url(url: str) -> str:
    """Strictly validate an external https:// URL before handing to xdg-open."""
    if not isinstance(url, str) or not url or len(url) > MAX_EXTERNAL_URL_LEN:
        raise SecurityError("external URL is empty or too long")
    if url.startswith("-"):
        raise SecurityError("external URL must not start with '-'")
    if any(ord(ch) <= 32 or ord(ch) == 127 for ch in url):
        raise SecurityError("external URL contains control or whitespace characters")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname:
        raise SecurityError("external URL must use https:// with a valid host")
    if parsed.username is not None or parsed.password is not None:
        raise SecurityError("external URL credentials are not allowed")
    if parsed.port not in (None, 443):
        raise SecurityError("external URL port is not allowed")
    return url


def validate_png(data: bytes) -> tuple[int, int]:
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise SecurityError("crest is not a PNG")
    offset = 8
    width = height = 0
    saw_ihdr = False
    saw_iend = False
    while offset + 12 <= len(data):
        length = int.from_bytes(data[offset : offset + 4], "big")
        chunk_type = data[offset + 4 : offset + 8]
        chunk_end = offset + 12 + length
        if length > CREST_MAX_BYTES or chunk_end > len(data):
            raise SecurityError("invalid PNG chunk length")
        payload = data[offset + 8 : offset + 8 + length]
        expected_crc = int.from_bytes(data[offset + 8 + length : chunk_end], "big")
        actual_crc = zlib.crc32(chunk_type)
        actual_crc = zlib.crc32(payload, actual_crc) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise SecurityError("invalid PNG CRC")
        if not saw_ihdr:
            if chunk_type != b"IHDR" or length != 13:
                raise SecurityError("PNG must begin with IHDR")
            width = int.from_bytes(payload[0:4], "big")
            height = int.from_bytes(payload[4:8], "big")
            if not (1 <= width <= CREST_MAX_DIMENSION and 1 <= height <= CREST_MAX_DIMENSION):
                raise SecurityError("PNG dimensions exceed limit")
            if payload[10] != 0 or payload[11] != 0 or payload[12] not in (0, 1):
                raise SecurityError("unsupported PNG encoding")
            saw_ihdr = True
        if chunk_type == b"IEND":
            if length != 0 or chunk_end != len(data):
                raise SecurityError("invalid PNG terminator")
            saw_iend = True
            break
        offset = chunk_end
    if not saw_ihdr or not saw_iend:
        raise SecurityError("truncated PNG")
    return width, height


def crest_meta_bytes(url: str, data: bytes, width: int, height: int) -> tuple[str, bytes]:
    digest = hashlib.sha256(data).hexdigest()
    meta = {
        "sha256": digest,
        "source": url,
        "width": width,
        "height": height,
    }
    return digest, (json.dumps(meta, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")


def validate_cached_crest(dir_fd: int, key: str) -> tuple[bool, dict[str, Any] | None]:
    if not KEY_RE.fullmatch(key):
        return False, None
    try:
        st = existing_regular_file(dir_fd, key + ".png")
        if st is None:
            return False, None
        data = read_file_at(dir_fd, key + ".png", CREST_MAX_BYTES)
        width, height = validate_png(data)
        meta_raw = read_file_at(dir_fd, key + ".meta", 4096)
        meta = json.loads(meta_raw.decode("utf-8"))
        if not isinstance(meta, dict):
            return False, None
        digest = hashlib.sha256(data).hexdigest()
        if meta.get("sha256") != digest:
            return False, None
        if int(meta.get("width", 0)) != width or int(meta.get("height", 0)) != height:
            return False, None
        source = str(meta.get("source", ""))
        validate_https_url(source, CREST_HOSTS)
        return True, {
            "key": key,
            "sha256": digest,
            "width": width,
            "height": height,
            "mtime_ns": st.st_mtime_ns,
            "size": st.st_size,
            "source": source,
        }
    except (OSError, ValueError, TypeError, json.JSONDecodeError, SecurityError):
        return False, None


def remove_cache_entry(dir_fd: int, key: str) -> None:
    if not KEY_RE.fullmatch(key):
        return
    for suffix in (".png", ".meta"):
        with contextlib.suppress(FileNotFoundError):
            os.unlink(key + suffix, dir_fd=dir_fd)


def sanitize_ics_text(value: str, max_len: int = 240) -> str:
    cleaned = "".join(ch if ord(ch) >= 32 and ord(ch) != 127 else " " for ch in str(value or ""))
    cleaned = re.sub(r"\s+", " ", cleaned).strip()[:max_len]
    cleaned = cleaned.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
    return cleaned


def export_ics_event(
    *,
    event_id: str,
    title: str,
    start_iso: str,
    duration_minutes: int = 120,
    location: str = "",
    description: str = "",
) -> str:
    """Write a sanitized RFC 5545 .ics calendar event atomically via dir_fd."""
    safe_id = re.sub(r"[^a-zA-Z0-9_-]", "-", str(event_id or "match")).strip("-")[:64] or "match"
    filename = f"omasports-{safe_id}.ics"
    if not ICS_FILENAME_RE.fullmatch(filename):
        raise SecurityError("invalid .ics filename")

    raw_iso = str(start_iso or "").strip()
    if raw_iso.endswith("Z"):
        raw_iso = raw_iso[:-1] + "+00:00"
    start_dt = datetime.fromisoformat(raw_iso).astimezone(timezone.utc)
    dur = max(15, min(int(duration_minutes or 120), 480))
    end_dt = start_dt + timedelta(minutes=dur)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    dt_start = start_dt.strftime("%Y%m%dT%H%M%SZ")
    dt_end = end_dt.strftime("%Y%m%dT%H%M%SZ")

    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//OmaSports//Omarchy//EN",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
        "BEGIN:VEVENT",
        f"UID:{safe_id}@omasports.local",
        f"DTSTAMP:{stamp}",
        f"DTSTART:{dt_start}",
        f"DTEND:{dt_end}",
        f"SUMMARY:{sanitize_ics_text(title, 160)}",
    ]
    if location:
        lines.append(f"LOCATION:{sanitize_ics_text(location, 160)}")
    if description:
        lines.append(f"DESCRIPTION:{sanitize_ics_text(description, 400)}")
    lines.extend(["END:VEVENT", "END:VCALENDAR", ""])
    payload = "\r\n".join(lines).encode("utf-8")

    fd = exports_dir()
    try:
        atomic_write_at(fd, filename, payload, mode=0o600)
    finally:
        os.close(fd)
    return os.path.join(canonical_home(), ".cache", "omarchy-omasports", "exports", filename)


def _trusted_executable(tool: str) -> str:
    executable = ALLOWED_TOOLS.get(tool)
    if executable is None:
        raise SecurityError("tool is not allowlisted")
    st = os.stat(executable, follow_symlinks=True)
    if not stat.S_ISREG(st.st_mode) or st.st_uid != 0 or not (st.st_mode & stat.S_IXUSR):
        raise SecurityError("tool executable failed trust check")
    return executable


def launch_external_url(url: str) -> None:
    safe_url = validate_external_https_url(url)
    executable = _trusted_executable("xdg-open")
    # xdg-open rejects "--"; the validated URL always starts with https://.
    subprocess.Popen(
        [executable, safe_url],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def send_desktop_notification(title: str, body: str, urgency: str = "normal") -> None:
    executable = _trusted_executable("notify-send")
    urg = urgency if urgency in {"low", "normal", "critical"} else "normal"
    clean_title = "".join(ch for ch in str(title or "OmaSports") if ord(ch) >= 32)[:160]
    clean_body = "".join(ch for ch in str(body or "") if ord(ch) >= 32 or ch == "\n")[:512]
    # The body is markup to notification daemons; provider text is not.
    clean_body = clean_body.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    subprocess.Popen(
        [executable, "-a", "OmaSports", "-u", urg, "--", clean_title, clean_body],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )

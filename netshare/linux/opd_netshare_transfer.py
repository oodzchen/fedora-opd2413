#!/usr/bin/python3
"""Shared file transfer protocol, path sanitization, and D-Bus helpers for OPD NetShare."""

from __future__ import annotations

from collections import deque
from dataclasses import dataclass
import hashlib
import hmac
import json
import mimetypes
import os
from pathlib import Path
import secrets
import socket
import subprocess
import threading
import time
from typing import Any, Callable

AP_GW_IP = "192.168.49.1"
TRANSFER_PORT = 24131
CHUNK_SIZE = 256 * 1024
MAX_HEADER_BYTES = 1024 * 1024
MAX_FILES_PER_BATCH = 5000

BUS_NAME = "local.opd2413.NetShare"
OBJ_PATH = "/local/opd2413/NetShare"


def derive_transfer_token(session_token: str) -> str:
    """Derive a scoped HMAC-SHA256 file-transfer token from the active P2P session token."""
    if not session_token:
        return ""
    return hmac.new(session_token.encode("utf-8"), b"opd-transfer-v1", hashlib.sha256).hexdigest()


def fmt_bytes(n: int) -> str:
    val = float(max(0, int(n)))
    for unit in ("B", "KiB", "MiB", "GiB"):
        if val < 1024.0 or unit == "GiB":
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024.0
    return f"{val:.1f} GiB"


def _truncate_utf8(segment: str, max_bytes: int = 200) -> str:
    if len(segment.encode("utf-8")) <= max_bytes:
        return segment
    out = []
    used = 0
    for ch in segment:
        b = len(ch.encode("utf-8"))
        if used + b > max_bytes:
            break
        out.append(ch)
        used += b
    return "".join(out)


def sanitize_rel_path(raw: str) -> Path:
    """Sanitize untrusted relative path into a safe, bounded local relative Path."""
    text = str(raw or "").replace("\\", "/")
    parts: list[str] = []
    for seg in text.split("/"):
        cleaned = "".join(ch for ch in seg if ord(ch) >= 32 and ord(ch) != 127).strip()
        if not cleaned or cleaned in (".", ".."):
            continue
        cleaned = _truncate_utf8(cleaned, 200)
        if not cleaned or cleaned in (".", ".."):
            continue
        parts.append(cleaned)
    if not parts:
        return Path("file")
    return Path(*parts)


def unique_dest_path(base_dir: Path, rel_path: Path) -> Path:
    """Resolve rel_path strictly inside base_dir, picking a unique non-existing filename."""
    base_resolved = base_dir.resolve()
    safe_rel = sanitize_rel_path(rel_path.as_posix())
    target_dir = (base_resolved / safe_rel.parent).resolve()
    if target_dir != base_resolved and base_resolved not in target_dir.parents:
        raise ValueError(f"Path escapes base directory: {rel_path}")
    target_dir.mkdir(parents=True, exist_ok=True)

    candidate = target_dir / safe_rel.name
    if not candidate.exists() and not candidate.is_symlink():
        return candidate

    stem = safe_rel.stem or "file"
    suffix = safe_rel.suffix
    idx = 1
    while True:
        name = _truncate_utf8(f"{stem} ({idx})", max(1, 200 - len(suffix.encode("utf-8")))) + suffix
        cand = target_dir / name
        if not cand.exists() and not cand.is_symlink():
            return cand
        idx += 1


def default_receive_dir() -> Path:
    """Return ~/Downloads/OPD-NetShare (or xdg DOWNLOAD/OPD-NetShare), ensuring it exists."""
    downloads = Path.home() / "Downloads"
    try:
        res = subprocess.run(
            ["xdg-user-dir", "DOWNLOAD"],
            text=True,
            capture_output=True,
            timeout=2.0,
            check=False,
        )
        out = res.stdout.strip()
        if res.returncode == 0 and out:
            downloads = Path(out).expanduser()
    except (OSError, subprocess.SubprocessError):
        pass
    dest = downloads / "OPD-NetShare"
    dest.mkdir(parents=True, exist_ok=True)
    return dest


@dataclass(frozen=True)
class SendEntry:
    src_path: Path
    rel_path: str
    size: int
    mime: str


def collect_send_entries(paths: list[Path]) -> list[SendEntry]:
    """Collect regular files from explicit file/directory paths without following symlinks."""
    entries: list[SendEntry] = []
    for raw_path in paths:
        p = Path(raw_path).expanduser()
        if not p.exists() or p.is_symlink():
            continue
        if p.is_file():
            st = p.stat()
            mime = mimetypes.guess_type(str(p))[0] or "application/octet-stream"
            entries.append(SendEntry(src_path=p, rel_path=sanitize_rel_path(p.name).as_posix(), size=st.st_size, mime=mime))
        elif p.is_dir():
            root_name = sanitize_rel_path(p.name).as_posix()
            base_resolved = p.resolve()
            for dirpath, dirnames, filenames in os.walk(base_resolved, followlinks=False):
                # Do not recurse into symlinked subdirectories.
                dirnames[:] = sorted(d for d in dirnames if not (Path(dirpath) / d).is_symlink())
                rel_dir = Path(dirpath).relative_to(base_resolved)
                for fname in sorted(filenames):
                    fp = Path(dirpath) / fname
                    if fp.is_symlink() or not fp.is_file():
                        continue
                    st = fp.stat()
                    rel = (Path(root_name) / rel_dir / fname).as_posix()
                    mime = mimetypes.guess_type(str(fp))[0] or "application/octet-stream"
                    entries.append(SendEntry(src_path=fp, rel_path=sanitize_rel_path(rel).as_posix(), size=st.st_size, mime=mime))
        if len(entries) > MAX_FILES_PER_BATCH:
            raise ValueError(f"单次最多发送 {MAX_FILES_PER_BATCH} 个文件")
    if not entries:
        raise ValueError("未找到可发送的常规文件")
    return entries


class TransferCancelledError(RuntimeError):
    """Raised when a transfer is cancelled locally via notification or UI."""


class SpeedTracker:
    """Compute smoothed transfer rate in bytes/sec over a sliding time window."""

    def __init__(self, window_sec: float = 1.5) -> None:
        self.window_sec = max(0.2, float(window_sec))
        self._samples: deque[tuple[float, int]] = deque()

    def update(self, done_bytes: int, now: float | None = None) -> float:
        ts = time.monotonic() if now is None else float(now)
        done = max(0, int(done_bytes))
        if not self._samples:
            self._samples.append((ts, done))
            return 0.0
        if done < self._samples[-1][1]:
            self._samples.clear()
            self._samples.append((ts, done))
            return 0.0
        self._samples.append((ts, done))
        while len(self._samples) > 2 and (ts - self._samples[1][0]) >= self.window_sec:
            self._samples.popleft()
        dt = ts - self._samples[0][0]
        db = done - self._samples[0][1]
        if dt <= 0.001 or db <= 0:
            return 0.0
        return float(db) / dt


class KdeJobView:
    """Native KDE Plasma 6 task/notification progress tracker via org.kde.JobViewV3."""

    def __init__(self, start_loop: bool = False) -> None:
        self.start_loop = start_loop
        self._bus: Any = None
        self._tracker_path: str = ""
        self._sub_id: int = 0
        self._loop: Any = None
        self._loop_thread: threading.Thread | None = None
        self._on_cancel: Callable[[], None] | None = None
        self._lock = threading.Lock()
        self._terminated = False

    @staticmethod
    def build_job_properties(
        *,
        title: str | None = None,
        info_message: str | None = None,
        percent: int | None = None,
        speed_bps: float | int | None = None,
        processed_bytes: int | None = None,
        total_bytes: int | None = None,
        processed_files: int | None = None,
        total_files: int | None = None,
        label1: str | None = None,
        value1: str | None = None,
        label2: str | None = None,
        value2: str | None = None,
        dest_url: str | None = None,
    ) -> dict[str, Any]:
        from gi.repository import GLib  # noqa: E402

        props: dict[str, Any] = {}
        if title is not None:
            props["title"] = GLib.Variant("s", str(title))
        if info_message is not None:
            props["infoMessage"] = GLib.Variant("s", str(info_message))
        if percent is not None:
            props["percent"] = GLib.Variant("u", max(0, min(100, int(percent))))
        if speed_bps is not None:
            props["speed"] = GLib.Variant("t", max(0, int(speed_bps)))
        if processed_bytes is not None:
            props["processedBytes"] = GLib.Variant("t", max(0, int(processed_bytes)))
        if total_bytes is not None:
            props["totalBytes"] = GLib.Variant("t", max(0, int(total_bytes)))
        if processed_files is not None:
            props["processedFiles"] = GLib.Variant("t", max(0, int(processed_files)))
        if total_files is not None:
            props["totalFiles"] = GLib.Variant("t", max(0, int(total_files)))
        if label1 is not None:
            props["descriptionLabel1"] = GLib.Variant("s", str(label1))
        if value1 is not None:
            props["descriptionValue1"] = GLib.Variant("s", str(value1))
        if label2 is not None:
            props["descriptionLabel2"] = GLib.Variant("s", str(label2))
        if value2 is not None:
            props["descriptionValue2"] = GLib.Variant("s", str(value2))
        if dest_url is not None:
            props["destUrl"] = GLib.Variant("s", str(dest_url))
        return props

    def _cleanup_loop(self) -> None:
        loop = self._loop
        t = self._loop_thread
        self._loop = None
        self._loop_thread = None
        if loop is not None:
            try:
                loop.quit()
            except Exception:
                pass
        if t is not None and t.is_alive() and t is not threading.current_thread():
            t.join(timeout=1.0)

    def _handle_cancel_signal(self, _conn, _sender, _path, _iface, _sig, _params) -> None:
        cb = self._on_cancel
        if cb is not None:
            try:
                cb()
            except Exception:
                pass

    def start(
        self,
        *,
        desktop_entry: str = "opd-netshare",
        title: str = "",
        killable: bool = True,
        immediate: bool = True,
        on_cancel: Callable[[], None] | None = None,
    ) -> bool:
        try:
            import gi

            gi.require_version("GLib", "2.0")
            gi.require_version("Gio", "2.0")
            from gi.repository import Gio, GLib  # noqa: E402

            bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
            hints = {"immediate": GLib.Variant("b", bool(immediate))}
            capabilities = 1 if killable else 0
            res = bus.call_sync(
                "org.kde.kuiserver",
                "/JobViewServer",
                "org.kde.JobViewServerV2",
                "requestView",
                GLib.Variant("(sia{sv})", (str(desktop_entry), capabilities, hints)),
                GLib.VariantType("(o)"),
                Gio.DBusCallFlags.NONE,
                3000,
                None,
            )
            tracker_path = str(res.unpack()[0])
            if not tracker_path:
                return False

            with self._lock:
                self._bus = bus
                self._tracker_path = tracker_path
                self._on_cancel = on_cancel
                self._terminated = False

            if on_cancel is not None:
                self._sub_id = bus.signal_subscribe(
                    "org.kde.kuiserver",
                    "org.kde.JobViewV3",
                    "cancelRequested",
                    tracker_path,
                    None,
                    Gio.DBusSignalFlags.NONE,
                    self._handle_cancel_signal,
                )
                if self.start_loop:
                    self._loop = GLib.MainLoop()
                    self._loop_thread = threading.Thread(
                        target=self._loop.run,
                        daemon=True,
                        name="opd-kde-job-loop",
                    )
                    self._loop_thread.start()

            if title:
                self.update(title=title)
            return True
        except Exception:
            self._cleanup_loop()
            return False

    def update(self, **kwargs: Any) -> None:
        with self._lock:
            bus = self._bus
            path = self._tracker_path
            done = self._terminated
        if not bus or not path or done:
            return
        try:
            from gi.repository import Gio, GLib  # noqa: E402

            props = self.build_job_properties(**kwargs)
            if not props:
                return
            bus.call_sync(
                "org.kde.kuiserver",
                path,
                "org.kde.JobViewV3",
                "update",
                GLib.Variant("(a{sv})", (props,)),
                None,
                Gio.DBusCallFlags.NONE,
                1500,
                None,
            )
        except Exception:
            pass

    def terminate(self, error_code: int = 0, error_message: str = "", dest_url: str = "") -> None:
        with self._lock:
            if self._terminated:
                return
            self._terminated = True
            bus = self._bus
            path = self._tracker_path
            sub_id = self._sub_id
            self._sub_id = 0
        if bus and path:
            try:
                from gi.repository import Gio, GLib  # noqa: E402

                if dest_url and error_code == 0:
                    props = self.build_job_properties(dest_url=dest_url, percent=100, speed_bps=0)
                    bus.call_sync(
                        "org.kde.kuiserver",
                        path,
                        "org.kde.JobViewV3",
                        "update",
                        GLib.Variant("(a{sv})", (props,)),
                        None,
                        Gio.DBusCallFlags.NONE,
                        1500,
                        None,
                    )
                bus.call_sync(
                    "org.kde.kuiserver",
                    path,
                    "org.kde.JobViewV3",
                    "terminate",
                    GLib.Variant("(usa{sv})", (int(error_code), str(error_message), {})),
                    None,
                    Gio.DBusCallFlags.NONE,
                    1500,
                    None,
                )
                bus.flush_sync(None)
            except Exception:
                pass
            if sub_id:
                try:
                    bus.signal_unsubscribe(sub_id)
                except Exception:
                    pass
        self._cleanup_loop()


def _send_json_line(conn: socket.socket, obj: dict[str, Any]) -> None:
    raw = (json.dumps(obj, separators=(",", ":"), ensure_ascii=False) + "\n").encode("utf-8")
    conn.sendall(raw)


class _SocketReader:
    """Single byte-buffered reader supporting both JSON lines and exact binary payload reads."""

    def __init__(self, conn: socket.socket) -> None:
        self.conn = conn
        self.buf = bytearray()

    def read_json_line(self, max_bytes: int = MAX_HEADER_BYTES) -> dict[str, Any]:
        while True:
            nl = self.buf.find(b"\n")
            if nl != -1:
                line = bytes(self.buf[:nl])
                del self.buf[: nl + 1]
                obj = json.loads(line.decode("utf-8"))
                if not isinstance(obj, dict):
                    raise ValueError("Expected JSON object")
                return obj
            if len(self.buf) >= max_bytes:
                raise ValueError("Header line exceeds max size")
            chunk = self.conn.recv(65536)
            if not chunk:
                raise EOFError("Unexpected EOF while reading JSON line")
            self.buf.extend(chunk)

    def read_exact_to_file(
        self,
        fh: Any,
        size: int,
        hasher: Any,
        on_chunk: Callable[[int], None] | None = None,
        cancel_event: threading.Event | None = None,
    ) -> None:
        remaining = size
        stalled_since = time.monotonic()
        while remaining > 0:
            if cancel_event is not None and cancel_event.is_set():
                raise TransferCancelledError("传输已取消")
            if self.buf:
                take = min(len(self.buf), remaining)
                data = bytes(self.buf[:take])
                del self.buf[:take]
                stalled_since = time.monotonic()
            else:
                try:
                    data = self.conn.recv(min(CHUNK_SIZE, remaining))
                except socket.timeout:
                    if cancel_event is not None and cancel_event.is_set():
                        raise TransferCancelledError("传输已取消")
                    if time.monotonic() - stalled_since >= 30.0:
                        raise TimeoutError("Timed out waiting for peer data")
                    continue
                if not data:
                    raise EOFError(f"Unexpected EOF ({remaining} bytes remaining)")
                stalled_since = time.monotonic()
            fh.write(data)
            hasher.update(data)
            remaining -= len(data)
            if on_chunk is not None:
                on_chunk(len(data))


def _recv_json_line(conn: socket.socket, max_bytes: int = MAX_HEADER_BYTES) -> dict[str, Any]:
    return _SocketReader(conn).read_json_line(max_bytes=max_bytes)


def _validate_bind_host(bind_host: str) -> str:
    host = str(bind_host or "").strip()
    if host in ("", "0.0.0.0", "::"):
        raise ValueError(f"Refusing wildcard bind host: {bind_host!r}")
    return host


class TransferReceiverServer:
    """Authenticated TCP server bound to AP_GW_IP accepting pushed files from the paired phone."""

    def __init__(
        self,
        token_provider: Callable[[], str],
        save_dir: Path | None = None,
        bind_host: str = AP_GW_IP,
        bind_port: int = TRANSFER_PORT,
        on_start: Callable[[int, int, str, threading.Event], None] | None = None,
        on_progress: Callable[[str, int, int, int, int, float], None] | None = None,
        on_complete: Callable[[list[Path], int], None] | None = None,
        on_cancel: Callable[[], None] | None = None,
        on_error: Callable[[str], None] | None = None,
    ) -> None:
        self.token_provider = token_provider
        self.save_dir = save_dir
        self.bind_host = _validate_bind_host(bind_host)
        self.bind_port = int(bind_port)
        self.on_start = on_start
        self.on_progress = on_progress
        self.on_complete = on_complete
        self.on_cancel = on_cancel
        self.on_error = on_error

        self._lock = threading.Lock()
        self._dest_lock = threading.Lock()
        self._stop_event = threading.Event()
        self._srv_sock: socket.socket | None = None
        self._thread: threading.Thread | None = None
        self.actual_port: int = self.bind_port

    def start(self) -> int:
        with self._lock:
            if self._srv_sock is not None:
                return self.actual_port
            self._stop_event.clear()
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.bind((self.bind_host, self.bind_port))
            srv.listen(8)
            srv.settimeout(0.5)
            self._srv_sock = srv
            self.actual_port = srv.getsockname()[1]
            t = threading.Thread(target=self._accept_loop, args=(srv,), daemon=True, name="opd-xfer-rx")
            self._thread = t
            t.start()
            return self.actual_port

    def stop(self) -> None:
        with self._lock:
            self._stop_event.set()
            srv = self._srv_sock
            self._srv_sock = None
            t = self._thread
            self._thread = None
        if srv is not None:
            try:
                srv.close()
            except OSError:
                pass
        if t is not None and t.is_alive():
            t.join(timeout=1.5)

    def _accept_loop(self, srv: socket.socket) -> None:
        while not self._stop_event.is_set():
            try:
                conn, _addr = srv.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            threading.Thread(
                target=self._handle_client,
                args=(conn,),
                daemon=True,
                name="opd-xfer-rx-client",
            ).start()

    def _handle_client(self, conn: socket.socket) -> None:
        part_path: Path | None = None
        authed = False
        cancel_event = threading.Event()
        try:
            conn.settimeout(30.0)
            reader = _SocketReader(conn)
            header = reader.read_json_line()
            if header.get("op") != "push":
                _send_json_line(conn, {"ok": False, "error": "unsupported op"})
                return
            token = str(header.get("token") or "")
            expected = self.token_provider()
            if not expected or not hmac.compare_digest(token, expected):
                _send_json_line(conn, {"ok": False, "error": "unauthorized"})
                return
            authed = True

            raw_files = header.get("files")
            if not isinstance(raw_files, list) or not (1 <= len(raw_files) <= MAX_FILES_PER_BATCH):
                _send_json_line(conn, {"ok": False, "error": "invalid file list"})
                return

            specs: list[tuple[Path, int]] = []
            total_bytes = 0
            for item in raw_files:
                if not isinstance(item, dict):
                    _send_json_line(conn, {"ok": False, "error": "invalid file entry"})
                    return
                sz = item.get("size")
                if not isinstance(sz, int) or isinstance(sz, bool) or sz < 0:
                    _send_json_line(conn, {"ok": False, "error": "invalid file size"})
                    return
                rel_raw = str(item.get("rel_path") or item.get("name") or "file")
                specs.append((sanitize_rel_path(rel_raw), sz))
                total_bytes += sz

            save_root = (self.save_dir if self.save_dir is not None else default_receive_dir()).resolve()
            save_root.mkdir(parents=True, exist_ok=True)
            _send_json_line(conn, {"ok": True})

            count = len(specs)
            if self.on_start is not None:
                self.on_start(count, total_bytes, specs[0][0].as_posix(), cancel_event)

            saved_paths: list[Path] = []
            done_bytes = 0
            last_report = 0.0
            speed_tracker = SpeedTracker()
            speed_tracker.update(0)

            for idx, (rel_path, size) in enumerate(specs, start=1):
                if cancel_event.is_set() or self._stop_event.is_set():
                    raise TransferCancelledError("传输已取消")
                with self._dest_lock:
                    dest = unique_dest_path(save_root, rel_path)
                    part_path = dest.parent / f".{dest.name}.{secrets.token_hex(4)}.part"
                    part_path.touch()

                hasher = hashlib.sha256()

                def _on_chunk(n: int) -> None:
                    nonlocal done_bytes, last_report
                    done_bytes += n
                    speed_bps = speed_tracker.update(done_bytes)
                    if self.on_progress is not None:
                        now = time.monotonic()
                        if now - last_report >= 0.25 or done_bytes == total_bytes:
                            last_report = now
                            self.on_progress(rel_path.as_posix(), idx, count, done_bytes, total_bytes, speed_bps)

                if self.on_progress is not None:
                    self.on_progress(
                        rel_path.as_posix(),
                        idx,
                        count,
                        done_bytes,
                        total_bytes,
                        speed_tracker.update(done_bytes),
                    )

                conn.settimeout(1.0)
                with part_path.open("wb") as fh:
                    reader.read_exact_to_file(
                        fh,
                        size,
                        hasher,
                        on_chunk=_on_chunk,
                        cancel_event=cancel_event,
                    )
                conn.settimeout(30.0)

                trailer = reader.read_json_line()
                expected_sha = str(trailer.get("sha256") or "").strip().lower()
                actual_sha = hasher.hexdigest().lower()
                if not expected_sha or not hmac.compare_digest(expected_sha, actual_sha):
                    raise ValueError(f"SHA-256 mismatch for {rel_path.as_posix()}")

                with self._dest_lock:
                    if dest.exists() or dest.is_symlink():
                        dest = unique_dest_path(save_root, rel_path)
                    os.replace(part_path, dest)
                    part_path = None

                saved_paths.append(dest)
                _send_json_line(conn, {"ok": True, "saved": dest.relative_to(save_root).as_posix()})

            if self.on_complete is not None:
                self.on_complete(saved_paths, total_bytes)
        except TransferCancelledError:
            if part_path is not None:
                try:
                    part_path.unlink(missing_ok=True)
                except OSError:
                    pass
            try:
                _send_json_line(conn, {"ok": False, "error": "cancelled"})
            except OSError:
                pass
            if authed and self.on_cancel is not None:
                self.on_cancel()
        except Exception as exc:
            if part_path is not None:
                try:
                    part_path.unlink(missing_ok=True)
                except OSError:
                    pass
            try:
                _send_json_line(conn, {"ok": False, "error": str(exc)})
            except OSError:
                pass
            if authed and self.on_error is not None:
                self.on_error(str(exc))
        finally:
            try:
                conn.close()
            except OSError:
                pass


def run_send_offer(
    entries: list[SendEntry],
    token: str,
    notify_offer: Callable[[str, int, int, int, str], tuple[bool, str]],
    bind_host: str = AP_GW_IP,
    accept_timeout: float = 25.0,
    cancel_event: threading.Event | None = None,
    on_progress: Callable[[str, int, int, int, int, float], None] | None = None,
) -> tuple[bool, str]:
    """Open an ephemeral authenticated listener on bind_host and stream entries when pulled."""
    host = _validate_bind_host(bind_host)
    if not entries:
        return False, "没有可发送的文件"
    if not token:
        return False, "当前传输凭据无效"

    offer_id = secrets.token_hex(12)
    total_bytes = sum(e.size for e in entries)
    count = len(entries)

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    client: socket.socket | None = None
    try:
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        srv.bind((host, 0))
        srv.listen(4)
        srv.settimeout(0.5)
        port = srv.getsockname()[1]

        ok_notify, msg_notify = notify_offer(offer_id, port, count, total_bytes, entries[0].rel_path)
        if not ok_notify:
            return False, f"通知手机接收失败: {msg_notify}"

        deadline = time.monotonic() + accept_timeout
        reader: _SocketReader | None = None
        while time.monotonic() < deadline:
            if cancel_event is not None and cancel_event.is_set():
                return False, "已取消发送"
            try:
                cand, _addr = srv.accept()
            except socket.timeout:
                continue
            cand.settimeout(5.0)
            try:
                cand_reader = _SocketReader(cand)
                req = cand_reader.read_json_line()
                if (
                    req.get("op") == "pull"
                    and str(req.get("id") or "") == offer_id
                    and hmac.compare_digest(str(req.get("token") or ""), token)
                ):
                    client = cand
                    reader = cand_reader
                    break
                _send_json_line(cand, {"ok": False, "error": "unauthorized"})
            except Exception:
                pass
            try:
                cand.close()
            except OSError:
                pass

        if client is None or reader is None:
            return False, "等待手机连接传输通道超时"

        # Single-use offer listener: close immediately once peer authenticated.
        try:
            srv.close()
        except OSError:
            pass

        client.settimeout(30.0)
        _send_json_line(
            client,
            {
                "ok": True,
                "files": [{"rel_path": e.rel_path, "size": e.size, "mime": e.mime} for e in entries],
            },
        )

        done_bytes = 0
        last_report = 0.0
        speed_tracker = SpeedTracker()
        speed_tracker.update(0)
        for idx, entry in enumerate(entries, start=1):
            if cancel_event is not None and cancel_event.is_set():
                return False, "已取消发送"
            if on_progress is not None:
                on_progress(entry.rel_path, idx, count, done_bytes, total_bytes, speed_tracker.update(done_bytes))
            hasher = hashlib.sha256()
            with entry.src_path.open("rb") as fh:
                while True:
                    if cancel_event is not None and cancel_event.is_set():
                        return False, "已取消发送"
                    chunk = fh.read(CHUNK_SIZE)
                    if not chunk:
                        break
                    client.sendall(chunk)
                    hasher.update(chunk)
                    done_bytes += len(chunk)
                    speed_bps = speed_tracker.update(done_bytes)
                    if on_progress is not None:
                        now = time.monotonic()
                        if now - last_report >= 0.25 or done_bytes == total_bytes:
                            last_report = now
                            on_progress(entry.rel_path, idx, count, done_bytes, total_bytes, speed_bps)

            _send_json_line(client, {"sha256": hasher.hexdigest().lower()})
            ack = reader.read_json_line()
            if ack.get("ok") is not True:
                err = str(ack.get("error") or "手机校验或保存失败")
                return False, err

        return True, f"已发送 {count} 个文件 ({fmt_bytes(total_bytes)})"
    except Exception as exc:
        return False, str(exc)
    finally:
        for sock in (client, srv):
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass


def _dbus_call(method: str, params: Any, rtype: str, timeout_ms: int = 5000) -> tuple[Any, ...]:
    import gi

    gi.require_version("GLib", "2.0")
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib  # noqa: E402

    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    res = bus.call_sync(
        BUS_NAME,
        OBJ_PATH,
        BUS_NAME,
        method,
        params,
        GLib.VariantType(rtype),
        Gio.DBusCallFlags.NONE,
        timeout_ms,
        None,
    )
    return res.unpack()


def dbus_get_status() -> dict[str, Any]:
    return _dbus_call("GetStatus", None, "(a{sv})")[0]


def dbus_get_transfer_info() -> tuple[bool, str, str, int]:
    connected, peer_ip, token, ctrl_port = _dbus_call("GetTransferInfo", None, "(bssu)")
    return bool(connected), str(peer_ip), str(token), int(ctrl_port)


def dbus_request_transfer_link(hold_sec: int = 120) -> tuple[bool, str]:
    from gi.repository import GLib  # noqa: E402

    ok, msg = _dbus_call("RequestTransferLink", GLib.Variant("(u)", (int(hold_sec),)), "(bs)")
    return bool(ok), str(msg)


def dbus_release_transfer_link() -> bool:
    (ok,) = _dbus_call("ReleaseTransferLink", None, "(b)")
    return bool(ok)


def dbus_notify_transfer_offer(
    offer_id: str,
    port: int,
    file_count: int,
    total_bytes: int,
    first_name: str,
) -> tuple[bool, str]:
    from gi.repository import GLib  # noqa: E402

    ok, msg = _dbus_call(
        "NotifyTransferOffer",
        GLib.Variant("(suuts)", (offer_id, int(port), int(file_count), int(total_bytes), first_name)),
        "(bs)",
    )
    return bool(ok), str(msg)

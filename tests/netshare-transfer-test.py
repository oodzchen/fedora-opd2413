import hashlib
import hmac
import importlib.util
import json
from pathlib import Path
import socket
import tempfile
import threading
import unittest

MOD_PATH = Path(__file__).resolve().parent.parent / "netshare" / "linux" / "opd_netshare_transfer.py"
spec = importlib.util.spec_from_file_location("opd_netshare_transfer", MOD_PATH)
assert spec and spec.loader
xfer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(xfer)


def _recv_line_reader(sock: socket.socket) -> xfer._SocketReader:
    return xfer._SocketReader(sock)


class NetShareTransferTests(unittest.TestCase):
    def test_derive_transfer_token_vector(self) -> None:
        self.assertEqual(xfer.derive_transfer_token(""), "")
        expected = hmac.new(b"test-session-token-123", b"opd-transfer-v1", hashlib.sha256).hexdigest()
        self.assertEqual(xfer.derive_transfer_token("test-session-token-123"), expected)
        self.assertEqual(len(expected), 64)

    def test_sanitize_rel_path_and_unique_dest(self) -> None:
        self.assertEqual(xfer.sanitize_rel_path("/etc/passwd"), Path("etc/passwd"))
        self.assertEqual(xfer.sanitize_rel_path("..\\..\\foo/bar\x00baz.txt"), Path("foo/barbaz.txt"))
        self.assertEqual(xfer.sanitize_rel_path("../.."), Path("file"))
        self.assertEqual(xfer.sanitize_rel_path("docs/a/report.pdf"), Path("docs/a/report.pdf"))

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            p1 = xfer.unique_dest_path(base, Path("photo.jpg"))
            p1.write_bytes(b"1")
            p2 = xfer.unique_dest_path(base, Path("photo.jpg"))
            self.assertEqual(p1.name, "photo.jpg")
            self.assertEqual(p2.name, "photo (1).jpg")
            p2.write_bytes(b"2")
            p3 = xfer.unique_dest_path(base, Path("photo.jpg"))
            self.assertEqual(p3.name, "photo (2).jpg")

    def test_collect_send_entries_files_and_dirs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            f1 = root / "single.txt"
            f1.write_bytes(b"abc")
            sub = root / "folder" / "nested"
            sub.mkdir(parents=True)
            f2 = sub / "item.bin"
            f2.write_bytes(b"123456")

            entries = xfer.collect_send_entries([f1, root / "folder"])
            rels = [e.rel_path for e in entries]
            self.assertEqual(rels, ["single.txt", "folder/nested/item.bin"])
            self.assertEqual([e.size for e in entries], [3, 6])

    def test_receiver_server_rejects_bad_token_and_saves_valid_push(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            save_dir = Path(tmp)
            completed: list[tuple[list[Path], int]] = []
            done_ev = threading.Event()

            def on_complete(paths: list[Path], total: int) -> None:
                completed.append((paths, total))
                done_ev.set()

            srv = xfer.TransferReceiverServer(
                token_provider=lambda: "secret-tok",
                save_dir=save_dir,
                bind_host="127.0.0.1",
                bind_port=0,
                on_complete=on_complete,
            )
            port = srv.start()
            try:
                # 1. Invalid token must be rejected cleanly
                with socket.create_connection(("127.0.0.1", port), timeout=3.0) as bad_cli:
                    xfer._send_json_line(
                        bad_cli,
                        {"op": "push", "token": "wrong", "files": [{"rel_path": "a.txt", "size": 1}]},
                    )
                    resp = _recv_line_reader(bad_cli).read_json_line()
                    self.assertFalse(resp["ok"])

                # 2. Valid multi-file push (including 0-byte file and binary payload)
                payload1 = b"hello-opd-netshare" * 500
                payload2 = b""
                sha1 = hashlib.sha256(payload1).hexdigest()
                sha2 = hashlib.sha256(payload2).hexdigest()
                with socket.create_connection(("127.0.0.1", port), timeout=5.0) as cli:
                    reader = _recv_line_reader(cli)
                    xfer._send_json_line(
                        cli,
                        {
                            "op": "push",
                            "token": "secret-tok",
                            "files": [
                                {"rel_path": "../escape/note.txt", "size": len(payload1)},
                                {"rel_path": "empty.dat", "size": 0},
                            ],
                        },
                    )
                    self.assertTrue(reader.read_json_line()["ok"])
                    cli.sendall(payload1)
                    xfer._send_json_line(cli, {"sha256": sha1})
                    ack1 = reader.read_json_line()
                    self.assertTrue(ack1["ok"])

                    cli.sendall(payload2)
                    xfer._send_json_line(cli, {"sha256": sha2})
                    ack2 = reader.read_json_line()
                    self.assertTrue(ack2["ok"])

                self.assertTrue(done_ev.wait(timeout=3.0))
                self.assertEqual(len(completed), 1)
                self.assertEqual(completed[0][1], len(payload1))
                saved1 = save_dir / "escape" / "note.txt"
                saved2 = save_dir / "empty.dat"
                self.assertEqual(saved1.read_bytes(), payload1)
                self.assertEqual(saved2.read_bytes(), b"")

                # 3. Corrupted SHA-256 fails and leaves no stray .part files
                with socket.create_connection(("127.0.0.1", port), timeout=3.0) as bad_sha_cli:
                    reader = _recv_line_reader(bad_sha_cli)
                    xfer._send_json_line(
                        bad_sha_cli,
                        {"op": "push", "token": "secret-tok", "files": [{"rel_path": "corrupt.bin", "size": 4}]},
                    )
                    self.assertTrue(reader.read_json_line()["ok"])
                    bad_sha_cli.sendall(b"data")
                    xfer._send_json_line(bad_sha_cli, {"sha256": "0" * 64})
                    ack_bad = reader.read_json_line()
                    self.assertFalse(ack_bad["ok"])
                self.assertFalse((save_dir / "corrupt.bin").exists())
                self.assertEqual(list(save_dir.glob("*.part")), [])
            finally:
                srv.stop()

    def test_run_send_offer_pull_and_rejects_unauthorized(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            f1 = root / "hello.txt"
            data1 = b"tablet-to-phone-payload-" * 300
            f1.write_bytes(data1)
            sub = root / "album"
            sub.mkdir()
            f2 = sub / "pic.bin"
            data2 = b"\x00\x01\x02\x03" * 200
            f2.write_bytes(data2)

            entries = xfer.collect_send_entries([f1, sub])
            client_errors: list[Exception] = []
            pulled: dict[str, bytes] = {}

            def notify_offer(offer_id: str, port: int, count: int, total: int, first_name: str) -> tuple[bool, str]:
                self.assertEqual(count, 2)
                self.assertEqual(total, len(data1) + len(data2))
                self.assertEqual(first_name, "hello.txt")

                def _phone_pull() -> None:
                    try:
                        # First probe with wrong token; listener must reject and stay alive for real client
                        with socket.create_connection(("127.0.0.1", port), timeout=3.0) as bad:
                            xfer._send_json_line(bad, {"op": "pull", "id": offer_id, "token": "wrong"})
                            bad_resp = _recv_line_reader(bad).read_json_line()
                            self.assertFalse(bad_resp["ok"])

                        with socket.create_connection(("127.0.0.1", port), timeout=5.0) as cli:
                            reader = _recv_line_reader(cli)
                            xfer._send_json_line(cli, {"op": "pull", "id": offer_id, "token": "pull-tok"})
                            manifest = reader.read_json_line()
                            self.assertTrue(manifest["ok"])
                            for spec_item in manifest["files"]:
                                rel = spec_item["rel_path"]
                                sz = spec_item["size"]
                                h = hashlib.sha256()

                                class _Buf:
                                    def __init__(self) -> None:
                                        self.b = bytearray()

                                    def write(self, d: bytes) -> None:
                                        self.b.extend(d)

                                out_b = _Buf()
                                reader.read_exact_to_file(out_b, sz, h)
                                trailer = reader.read_json_line()
                                self.assertEqual(trailer["sha256"], h.hexdigest())
                                pulled[rel] = bytes(out_b.b)
                                xfer._send_json_line(cli, {"ok": True})
                    except Exception as exc:
                        client_errors.append(exc)

                threading.Thread(target=_phone_pull, daemon=True).start()
                return True, "sent"

            ok, msg = xfer.run_send_offer(
                entries,
                "pull-tok",
                notify_offer=notify_offer,
                bind_host="127.0.0.1",
                accept_timeout=5.0,
            )
            self.assertEqual(client_errors, [])
            self.assertTrue(ok, msg)
            self.assertEqual(pulled["hello.txt"], data1)
            self.assertEqual(pulled["album/pic.bin"], data2)

    def test_speed_tracker_and_kde_job_properties(self) -> None:
        tracker = xfer.SpeedTracker(window_sec=1.0)
        self.assertEqual(tracker.update(0, now=10.0), 0.0)
        self.assertAlmostEqual(tracker.update(1024 * 1024, now=10.5), 2.0 * 1024 * 1024, delta=1024.0)
        self.assertAlmostEqual(tracker.update(3 * 1024 * 1024, now=11.5), 2.0 * 1024 * 1024, delta=2048.0)

        props = xfer.KdeJobView.build_job_properties(
            title="正在发送到手机",
            percent=42,
            speed_bps=5_242_880,
            processed_bytes=4096,
            total_bytes=8192,
            processed_files=0,
            total_files=2,
            label1="文件",
            value1="a.bin",
            dest_url="file:///tmp/a.bin",
        )
        self.assertEqual(props["percent"].get_type_string(), "u")
        self.assertEqual(props["percent"].unpack(), 42)
        self.assertEqual(props["speed"].get_type_string(), "t")
        self.assertEqual(props["speed"].unpack(), 5_242_880)
        self.assertEqual(props["processedBytes"].unpack(), 4096)
        self.assertEqual(props["totalBytes"].unpack(), 8192)
        self.assertEqual(props["totalFiles"].get_type_string(), "t")
        self.assertEqual(props["descriptionLabel1"].unpack(), "文件")
        self.assertEqual(props["destUrl"].unpack(), "file:///tmp/a.bin")

    def test_receiver_server_mid_transfer_cancel_cleans_part(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            save_dir = Path(tmp)
            started_ev = threading.Event()
            cancelled_ev = threading.Event()
            errors: list[str] = []
            cancel_handle: list[threading.Event] = []

            def on_start(_count: int, _total: int, _first: str, cev: threading.Event) -> None:
                cancel_handle.append(cev)
                started_ev.set()

            srv = xfer.TransferReceiverServer(
                token_provider=lambda: "cancel-tok",
                save_dir=save_dir,
                bind_host="127.0.0.1",
                bind_port=0,
                on_start=on_start,
                on_cancel=cancelled_ev.set,
                on_error=errors.append,
            )
            port = srv.start()
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=5.0) as cli:
                    reader = _recv_line_reader(cli)
                    xfer._send_json_line(
                        cli,
                        {"op": "push", "token": "cancel-tok", "files": [{"rel_path": "big.bin", "size": 1024 * 1024}]},
                    )
                    self.assertTrue(reader.read_json_line()["ok"])
                    self.assertTrue(started_ev.wait(timeout=2.0))
                    cli.sendall(b"partial-data")
                    cancel_handle[0].set()
                    resp = reader.read_json_line()
                    self.assertFalse(resp["ok"])
                    self.assertEqual(resp["error"], "cancelled")

                self.assertTrue(cancelled_ev.wait(timeout=2.0))
                self.assertEqual(errors, [])
                self.assertFalse((save_dir / "big.bin").exists())
                self.assertEqual(list(save_dir.glob("*.part")), [])
            finally:
                srv.stop()


if __name__ == "__main__":
    unittest.main(verbosity=2)

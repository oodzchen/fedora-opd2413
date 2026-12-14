#!/usr/bin/env python3
"""Offline unit tests for opd-netshare-daemon IPv6 and fast-discovery helpers."""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import socket
import sys
import threading
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[1]
DAEMON_PATH = REPO_ROOT / "netshare" / "linux" / "opd-netshare-daemon"

loader = importlib.machinery.SourceFileLoader("opd_netshare_daemon", str(DAEMON_PATH))
spec = importlib.util.spec_from_loader("opd_netshare_daemon", loader)
assert spec is not None
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)


class NetShareDaemonTests(unittest.TestCase):
    def test_pick_ap_candidates_peer_sta_freq(self) -> None:
        allowed = {5180, 5220, 5240, 5745, 5785}
        self.assertEqual(
            mod.pick_ap_candidates(None, allowed),
            [5220, 5240, 5785, 2462],
        )
        self.assertEqual(
            mod.pick_ap_candidates(None, allowed, preferred_5g=5745, peer_sta_freq=5240),
            [5240, 2462],
        )
        self.assertEqual(
            mod.pick_ap_candidates(None, allowed, preferred_5g=5240, failed_freqs={5240: 9999999999.0}, now=100.0, peer_sta_freq=5240),
            [2462, 5240],
        )
        self.assertEqual(
            mod.pick_ap_candidates(5180, allowed, peer_sta_freq=5240),
            [2462],
        )

    def test_normalize_v6_addr(self) -> None:
        self.assertEqual(
            mod.normalize_v6_addr("fe80::1234:56ff:fe78:9abc%p2p0", require_link_local=True),
            "fe80::1234:56ff:fe78:9abc",
        )
        self.assertEqual(mod.normalize_v6_addr("240e:3b3:1234:5678::1", require_link_local=True), "")
        self.assertEqual(
            mod.normalize_v6_addr("240e:3b3:1234:5678:0:2413:49:1"),
            "240e:3b3:1234:5678:0:2413:49:1",
        )
        self.assertEqual(mod.normalize_v6_addr("fe80::1"), "")
        self.assertEqual(mod.normalize_v6_addr("not-an-ip"), "")

    def test_wait_for_peer_hello(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.state = "advertising"

        s_srv, s_cli = socket.socketpair()
        try:
            d.rfcomm_sock = s_srv
            s_cli.sendall(b'{"event":"hello","sta_freq":5240}\n{"ip":"192.168.49.113"}\n')
            sta, rest = d._wait_for_peer_hello(s_srv)
            self.assertEqual(sta, 5240)
            self.assertEqual(rest, b'{"ip":"192.168.49.113"}\n')
        finally:
            s_srv.close()
            s_cli.close()

        s_srv2, s_cli2 = socket.socketpair()
        try:
            d.rfcomm_sock = s_srv2
            s_cli2.sendall(b'{"ip":"192.168.49.113"}\n')
            sta, rest = d._wait_for_peer_hello(s_srv2)
            self.assertIsNone(sta)
            self.assertEqual(rest, b'{"ip":"192.168.49.113"}\n')
        finally:
            s_srv2.close()
            s_cli2.close()

    def test_apply_peer_route_ipv6_lifecycle(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.ap_lock = threading.RLock()
        d.wpas_proc = object()
        d.mode = "auto"
        d.state = "advertising"
        d.freq = 5240
        d.wlp_has_def = False
        d.wlp_net_ok = False
        d.failed_freqs = {5240: 123.0}
        d.p2p_v6_ip = ""
        d.p2p_v6_ll = ""
        d._unregister_adv = lambda: None
        d._emit_status = lambda: None

        cmds: list[list[str]] = []

        def fake_run(cmd, check=False, timeout=10.0):
            cmds.append(list(cmd))
            return mock.Mock(returncode=0, stdout="", stderr="")

        with mock.patch.object(mod, "run_cmd", side_effect=fake_run):
            d._apply_peer_route(
                "192.168.49.113",
                v6_ll="fe80::1234:56ff:fe78:9abc",
                v6_ip="240e:3b3:1111:2222:0:2413:49:1",
                v6_out="rmnet_data3",
            )
            self.assertEqual(d.p2p_v6_ip, "240e:3b3:1111:2222:0:2413:49:1")
            self.assertIn(
                ["ip", "-6", "addr", "replace", "240e:3b3:1111:2222:0:2413:49:1/128", "dev", "p2p0", "nodad"],
                cmds,
            )
            self.assertIn(
                [
                    "ip",
                    "-6",
                    "route",
                    "replace",
                    "default",
                    "via",
                    "fe80::1234:56ff:fe78:9abc",
                    "dev",
                    "p2p0",
                    "proto",
                    "static",
                    "src",
                    "240e:3b3:1111:2222:0:2413:49:1",
                    "metric",
                    "700",
                ],
                cmds,
            )

            # DHCPACK without v6 fields must preserve existing v6 config
            cmds.clear()
            d._apply_peer_route("192.168.49.113")
            self.assertEqual(d.p2p_v6_ip, "240e:3b3:1111:2222:0:2413:49:1")
            self.assertTrue(any("2400:3200::1" in c for c in cmds))

            # Prefix change deletes old /128 and replaces with new /128
            cmds.clear()
            d._apply_peer_route(
                "192.168.49.113",
                v6_ll="fe80::1234:56ff:fe78:9abc",
                v6_ip="2409:8900:aaaa:bbbb:0:2413:49:1",
                v6_out="wlan0",
            )
            self.assertIn(["ip", "-6", "addr", "del", "240e:3b3:1111:2222:0:2413:49:1/128", "dev", "p2p0"], cmds)
            self.assertEqual(d.p2p_v6_ip, "2409:8900:aaaa:bbbb:0:2413:49:1")

            # Upstream switches to IPv4-only -> clears IPv6 cleanly
            cmds.clear()
            d._apply_peer_route("192.168.49.113", v6_ll="", v6_ip="", v6_out="none")
            self.assertEqual(d.p2p_v6_ip, "")
            self.assertIn(["ip", "-6", "route", "del", "default", "dev", "p2p0"], cmds)
            self.assertIn(["ip", "-6", "addr", "del", "2409:8900:aaaa:bbbb:0:2413:49:1/128", "dev", "p2p0"], cmds)

    def test_drain_proc_log_signals_ap_enabled(self) -> None:
        import io

        d = object.__new__(mod.NetShareDaemon)
        ev = threading.Event()
        proc = mock.Mock()
        proc.stdout = io.StringIO("p2p0: interface state UNINITIALIZED->HT_SCAN\np2p0: AP-ENABLED\n")
        d._drain_proc_log("wpa_supplicant", proc, ev)
        self.assertTrue(ev.is_set())
        self.assertIn("--no-ping", DAEMON_PATH.read_text(encoding="utf-8"))

    def test_p2p_failed_cools_both_requested_and_shifted_freq(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "force"
        d.state = "advertising"
        d.freq = 5200
        d.requested_freq = 5180
        d.last_wlp_5g_freq = None
        d.failed_freqs = {}
        rfcomm_sock = mock.Mock()
        d.rfcomm_sock = rfcomm_sock
        d._stop_ap_and_routes = mock.Mock()
        d._start_ap = mock.Mock()
        d._send_start_payload = mock.Mock()
        d._emit_status = mock.Mock()

        with mock.patch.object(mod, "get_wlp1s0_freq", return_value=None), mock.patch.object(
            mod, "get_ap_allowed_5g_freqs", return_value={5180, 5200}
        ):
            d._handle_peer_p2p_failed(rfcomm_sock, "AA:BB:CC:DD:EE:FF", failed_freq=5200, sta_freq=0)

        self.assertIn(5180, d.failed_freqs)
        self.assertIn(5200, d.failed_freqs)
        d._start_ap.assert_called_once_with(freq_override=2462)
        d._send_start_payload.assert_called_once_with(rfcomm_sock, "AA:BB:CC:DD:EE:FF")

    def test_ctrl_tcp_upgrade_decouples_rfcomm_disconnect(self) -> None:
        import json
        import time

        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "force"
        d.state = "connected"
        d.freq = 5200
        d.requested_freq = 5180
        d.peer_ip = "192.168.49.113"
        d.session_token = "secret-token-1234"
        d.ctrl_server_sock = None
        d.ctrl_sock = None
        d.ctrl_upgraded = False
        d.last_ctrl_rx = 0.0
        d.last_keepalive = 0.0
        d.rfcomm_had_lease = False
        d.ap_started_for_session = True
        d.failed_freqs = {}
        rfcomm_sock = mock.Mock()
        d.rfcomm_sock = rfcomm_sock
        d._teardown_session = mock.Mock()

        port = d._start_ctrl_server(bind_host="127.0.0.1", bind_port=0)
        try:
            # Invalid token must be rejected
            bad = socket.create_connection(("127.0.0.1", port), timeout=2.0)
            try:
                bad.sendall(b'{"event":"auth","token":"wrong"}\n')
                self.assertEqual(bad.recv(1024), b"")
            finally:
                bad.close()

            # Valid token upgrades control channel
            with mock.patch.object(mod.GLib, "idle_add") as idle_add, mock.patch.object(
                mod.GLib, "timeout_add"
            ):
                cli = socket.create_connection(("127.0.0.1", port), timeout=2.0)
                try:
                    cli.settimeout(2.0)
                    cli.sendall(
                        json.dumps(
                            {
                                "event": "auth",
                                "token": "secret-token-1234",
                                "ip": "192.168.49.113",
                                "upstream": "rmnet_data2",
                            }
                        ).encode("utf-8")
                        + b"\n"
                    )
                    ack = cli.recv(1024).decode("utf-8")
                    self.assertIn('"auth_ok"', ack)
                    self.assertTrue(d.ctrl_upgraded)
                    self.assertIsNotNone(d.ctrl_sock)
                    self.assertTrue(d.rfcomm_had_lease)
                    deadline = time.monotonic() + 1.0
                    while not idle_add.called and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertTrue(idle_add.called)

                    before_rx = d.last_ctrl_rx
                    time.sleep(0.02)
                    cli.sendall(b'{"event":"pong"}\n')
                    deadline = time.monotonic() + 1.0
                    while d.last_ctrl_rx <= before_rx and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertGreater(d.last_ctrl_rx, before_rx)

                    # RFCOMM dropping must NOT tear down the upgraded session
                    d._on_peer_disconnect_work(rfcomm_sock, "rfcomm disconnected")
                    d._teardown_session.assert_not_called()
                    self.assertIsNone(d.rfcomm_sock)
                    rfcomm_sock.close.assert_called_once()
                    ctrl_sock_ref = d.ctrl_sock
                finally:
                    cli.close()
                    deadline = time.monotonic() + 1.0
                    while idle_add.call_count < 2 and time.monotonic() < deadline:
                        time.sleep(0.01)

                # Closing TCP control channel DOES tear down the session when STA is gone
                with mock.patch.object(mod, "query_station_stats", return_value=("", 0, 0)), mock.patch.object(
                    mod, "run_cmd", return_value=mock.Mock(returncode=0, stdout="", stderr="")
                ):
                    d._on_ctrl_disconnect_work(ctrl_sock_ref, "p2p control disconnected")
                d._teardown_session.assert_called_once_with(send_stop=False, keep_bt_on=True)
        finally:
            d._stop_ctrl_server()

    def test_teardown_keeps_profile_when_keep_bt_on(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.state = "connected"
        d.peer_mac = "AA:BB:CC:DD:EE:FF"
        d.session_token = "tok"
        d.ctrl_upgraded = False
        d.ctrl_sock = None
        d.ctrl_server_sock = None
        d.rfcomm_sock = None
        d._unregister_adv = mock.Mock()
        d._unregister_profile = mock.Mock()
        d._stop_ap_and_routes = mock.Mock()
        d._ensure_bt_powered = mock.Mock()
        d._emit_status = mock.Mock()

        d._teardown_session(send_stop=False, keep_bt_on=True)
        d._unregister_profile.assert_not_called()
        d._ensure_bt_powered.assert_not_called()
        self.assertEqual(d.state, "idle")

        d.state = "connected"
        d._teardown_session(send_stop=False, keep_bt_on=False)
        d._unregister_profile.assert_called_once()
        d._ensure_bt_powered.assert_called_once_with(False)

    def test_sta_disconnected_fast_teardown(self) -> None:
        import io

        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.state = "connected"
        d.mode = "auto"
        d.ctrl_upgraded = True
        bad_sock = mock.Mock()
        bad_sock.sendall.side_effect = OSError("broken pipe")
        d.ctrl_sock = bad_sock
        d.rfcomm_sock = None
        d._teardown_session = mock.Mock()

        proc = mock.Mock()
        proc.stdout = io.StringIO("p2p0: AP-STA-DISCONNECTED 02:00:00:00:00:01\n")
        with mock.patch.object(mod.GLib, "idle_add") as idle_add:
            d._drain_proc_log("wpa_supplicant", proc, None)
            idle_add.assert_called_with(d._on_sta_disconnected_cb)

        with mock.patch.object(mod.time, "sleep"), mock.patch.object(
            mod, "query_station_stats", return_value=("", 0, 0)
        ), mock.patch.object(
            mod, "run_cmd", return_value=mock.Mock(returncode=0, stdout="", stderr="")
        ), mock.patch.object(mod.GLib, "timeout_add") as timeout_add:
            d._on_sta_disconnected_work()
            d._teardown_session.assert_called_once_with(send_stop=False, keep_bt_on=True)
            timeout_add.assert_called_once()

    def test_derive_transfer_token_and_dbus_methods(self) -> None:
        self.assertEqual(mod.derive_transfer_token(""), "")
        tok = mod.derive_transfer_token("abc123")
        self.assertEqual(len(tok), 64)

        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.mode = "auto"
        d.state = "idle"
        d.allowed_peers = ["AA:BB:CC:DD:EE:FF"]
        d.session_token = "sess-tok"
        d.peer_ip = "192.168.49.113"
        d.ctrl_upgraded = True
        fake_sock = mock.Mock()
        d.ctrl_sock = fake_sock
        d.rfcomm_sock = None
        d.transfer_hold_until = 0.0
        d._schedule_eval = mock.Mock()
        d._emit_status = mock.Mock()

        def call_dbus(method: str, *args):
            inv = mock.Mock()
            params = None if not args else mock.Mock(unpack=lambda: args)
            d._on_main_call(None, None, None, None, method, params, inv)
            inv.return_value.assert_called_once()
            return inv.return_value.call_args[0][0].unpack()

        # RequestTransferLink activates hold and schedules eval
        ok, msg = call_dbus("RequestTransferLink", 90)
        self.assertTrue(ok)
        self.assertEqual(msg, "connecting")
        self.assertGreater(d.transfer_hold_until, mod.time.monotonic())
        d._schedule_eval.assert_called_once()

        # ReleaseTransferLink trims hold window
        (rel_ok,) = call_dbus("ReleaseTransferLink")
        self.assertTrue(rel_ok)
        self.assertLessEqual(d.transfer_hold_until, mod.time.monotonic() + 15.5)

        # GetTransferInfo + NotifyTransferOffer when connected
        d.state = "connected"
        conn, pip, xtok, cport = call_dbus("GetTransferInfo")
        self.assertTrue(conn)
        self.assertEqual(pip, "192.168.49.113")
        self.assertEqual(xtok, mod.derive_transfer_token("sess-tok"))
        self.assertEqual(cport, mod.CTRL_PORT)

        off_ok, off_msg = call_dbus("NotifyTransferOffer", "offer_12345678", 24500, 2, 1024, "a.txt")
        self.assertTrue(off_ok, off_msg)
        fake_sock.sendall.assert_called_once()
        sent_json = json.loads(fake_sock.sendall.call_args[0][0].decode("utf-8"))
        self.assertEqual(sent_json["cmd"], "transfer_offer")
        self.assertEqual(sent_json["id"], "offer_12345678")
        self.assertEqual(sent_json["port"], 24500)

    def test_apply_peer_route_transfer_only_keeps_wlp_route(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.ap_lock = threading.RLock()
        d.wpas_proc = object()
        d.mode = "auto"
        d.wlp_has_def = True
        d.wlp_net_ok = True
        d.transfer_hold_until = mod.time.monotonic() + 120.0
        d.active_metric = 0
        d.freq = 5220
        d.requested_freq = 5220
        d.last_wlp_5g_freq = None
        d.failed_freqs = {}
        d.p2p_v6_ip = ""
        d.p2p_v6_ll = ""
        d._unregister_adv = mock.Mock()
        d._emit_status = mock.Mock()

        with mock.patch.object(mod, "run_cmd") as run_cmd_mock:
            d._apply_peer_route("192.168.49.113")

        self.assertEqual(d.state, "connected")
        self.assertEqual(d.active_metric, 0)
        run_cmd_mock.assert_not_called()

    def test_derive_ap_mac(self) -> None:
        with mock.patch.object(mod.Path, "read_text", return_value="00:11:22:33:44:56\n"):
            mac = mod.derive_ap_mac("phy0")
        self.assertEqual(mac, "02:11:22:33:44:57")
        self.assertEqual(int(mac.split(":")[0], 16) & 0x03, 0x02)

        with mock.patch.object(mod.Path, "read_text", side_effect=OSError("missing")):
            self.assertEqual(mod.derive_ap_mac("phy0"), "02:24:13:00:49:01")

        with mock.patch.object(mod.Path, "read_text", return_value="not-a-mac"):
            self.assertEqual(mod.derive_ap_mac("phy0"), "02:24:13:00:49:01")

    def test_ctrl_server_rapid_restart_same_port(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.ctrl_server_sock = None
        d.ctrl_accept_thread = None

        port = d._start_ctrl_server(bind_host="127.0.0.1", bind_port=0)
        try:
            for _ in range(5):
                prev_thr = d.ctrl_accept_thread
                assert prev_thr is not None
                restarted = d._start_ctrl_server(bind_host="127.0.0.1", bind_port=port)
                self.assertEqual(restarted, port)
                self.assertFalse(prev_thr.is_alive())
        finally:
            d._stop_ctrl_server()
        self.assertIsNone(d.ctrl_accept_thread)

    def test_p2p_failed_skips_channel_shifted_into_cooled(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "force"
        d.state = "advertising"
        d.freq = 5220
        d.requested_freq = 5220
        d.last_wlp_5g_freq = None
        d.failed_freqs = {}
        rfcomm_sock = mock.Mock()
        d.rfcomm_sock = rfcomm_sock
        d._stop_ap_and_routes = mock.Mock()
        d._send_start_payload = mock.Mock()
        d._emit_status = mock.Mock()

        calls: list[int | None] = []

        def fake_start_ap(freq_override=None, peer_sta_freq=None, disable_ht40=False):
            calls.append(freq_override)
            d.requested_freq = freq_override
            if freq_override == 5240:
                d.freq = 5220  # Simulated BSS overlap shift back to cooled 5220
            else:
                d.freq = freq_override

        d._start_ap = fake_start_ap
        with mock.patch.object(mod, "get_wlp1s0_freq", return_value=None), mock.patch.object(
            mod, "get_ap_allowed_5g_freqs", return_value={5220, 5240, 5785}
        ):
            d._handle_peer_p2p_failed(rfcomm_sock, "AA:BB:CC:DD:EE:FF", failed_freq=5220, sta_freq=0)

        self.assertEqual(calls, [5240, 5785])
        self.assertIn(5220, d.failed_freqs)
        self.assertIn(5240, d.failed_freqs)
        self.assertEqual(d.freq, 5785)
        d._send_start_payload.assert_called_once_with(rfcomm_sock, "AA:BB:CC:DD:EE:FF")

    def test_start_ap_with_fallback_retries_20mhz_on_timeout(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.freq = 5240
        d.requested_freq = 5240
        d._stop_ap_and_routes = mock.Mock()

        calls: list[tuple[int | None, int | None, bool]] = []

        def fake_start_ap(freq_override=None, peer_sta_freq=None, disable_ht40=False):
            calls.append((freq_override, peer_sta_freq, disable_ht40))
            if not disable_ht40:
                d.freq = 5240
                raise RuntimeError("Timed out waiting for p2p0 AP enable")
            d.freq = freq_override or 5240

        d._start_ap = fake_start_ap
        d._start_ap_with_fallback(peer_sta_freq=5240)

        self.assertEqual(calls, [(None, 5240, False), (5240, None, True)])
        d._stop_ap_and_routes.assert_called_once()
        self.assertEqual(d.freq, 5240)

    def test_evaluate_state_wlp_down_debounce(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.suspended = False
        d.mode = "auto"
        d.state = "idle"
        d.allowed_peers = ["AA:BB:CC:DD:EE:FF"]
        d.wlp_net_ok = False
        d.wlp_has_def = True
        d.wlp_ok_streak = 0
        d.wlp_down_streak = 0
        d.failed_freqs = {}
        d.transfer_hold_until = 0.0
        d.peer_ip = ""
        d.active_metric = 0
        d._begin_advertising = mock.Mock()
        d._teardown_session = mock.Mock()
        d._apply_peer_route = mock.Mock()

        d._evaluate_state()
        self.assertEqual(d.wlp_down_streak, 1)
        d._begin_advertising.assert_not_called()

        d._evaluate_state()
        self.assertEqual(d.wlp_down_streak, 2)
        d._begin_advertising.assert_called_once()

        d.wlp_down_streak = 0
        d.wlp_has_def = False
        d._begin_advertising.reset_mock()
        d._evaluate_state()
        self.assertEqual(d.wlp_down_streak, 1)
        d._begin_advertising.assert_called_once()

    def test_ctrl_disconnect_grace_hot_reconnect(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "auto"
        d.state = "connected"
        d.peer_ip = "192.168.49.113"
        d.session_token = "secret-token-hot"
        d.ctrl_server_sock = None
        d.ctrl_sock = None
        d.ctrl_upgraded = False
        d.ctrl_disconnect_grace_until = 0.0
        d.last_ctrl_rx = 0.0
        d.last_keepalive = 0.0
        d.rfcomm_had_lease = False
        d.rfcomm_sock = None
        d.failed_freqs = {}
        d._teardown_session = mock.Mock()

        port = d._start_ctrl_server(bind_host="127.0.0.1", bind_port=0)
        try:
            with mock.patch.object(mod.GLib, "idle_add"), mock.patch.object(mod.GLib, "timeout_add") as timeout_add:
                cli1 = socket.create_connection(("127.0.0.1", port), timeout=2.0)
                try:
                    cli1.settimeout(2.0)
                    cli1.sendall(b'{"event":"auth","token":"secret-token-hot","ip":"192.168.49.113"}\n')
                    self.assertIn('"auth_ok"', cli1.recv(1024).decode("utf-8"))
                    first_sock = d.ctrl_sock
                    self.assertIsNotNone(first_sock)
                finally:
                    cli1.close()

                with mock.patch.object(mod, "query_station_stats", return_value=("573.5 MBit/s", 10, 20)):
                    d._on_ctrl_disconnect_work(first_sock, "p2p control disconnected", immediate=False)

                d._teardown_session.assert_not_called()
                self.assertIsNone(d.ctrl_sock)
                self.assertGreater(d.ctrl_disconnect_grace_until, 0.0)
                self.assertTrue(timeout_add.called)

                cli2 = socket.create_connection(("127.0.0.1", port), timeout=2.0)
                try:
                    cli2.settimeout(2.0)
                    cli2.sendall(b'{"event":"auth","token":"secret-token-hot","ip":"192.168.49.113"}\n')
                    self.assertIn('"auth_ok"', cli2.recv(1024).decode("utf-8"))
                    self.assertIsNotNone(d.ctrl_sock)
                    self.assertEqual(d.ctrl_disconnect_grace_until, 0.0)
                    d._teardown_session.assert_not_called()
                finally:
                    cli2.close()
        finally:
            d._stop_ctrl_server()

    def test_ctrl_disconnect_grace_expires(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "auto"
        d.state = "connected"
        d.ctrl_upgraded = True
        d.ctrl_sock = None
        d.ctrl_disconnect_grace_until = mod.time.monotonic() - 1.0
        d._teardown_session = mock.Mock()

        with mock.patch.object(mod.GLib, "timeout_add") as timeout_add:
            d._check_ctrl_grace_work()

        self.assertEqual(d.ctrl_disconnect_grace_until, 0.0)
        d._teardown_session.assert_called_once_with(send_stop=False, keep_bt_on=True)
        timeout_add.assert_called_once()

    def test_ctrl_explicit_stop_request_tears_down_immediately(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "auto"
        d.state = "connected"
        d.ctrl_server_sock = mock.Mock()
        sock = mock.Mock()
        d.ctrl_sock = sock
        d.ctrl_disconnect_grace_until = 0.0
        d._teardown_session = mock.Mock()

        with mock.patch.object(mod, "query_station_stats", return_value=("573.5 MBit/s", 10, 20)), mock.patch.object(
            mod.GLib, "timeout_add"
        ) as timeout_add:
            d._on_ctrl_disconnect_work(sock, "phone requested stop", immediate=True)

        d._teardown_session.assert_called_once_with(send_stop=False, keep_bt_on=True)
        timeout_add.assert_called_once()

    def test_close_rfcomm_stop_reason_payload(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.ctrl_upgraded = False
        d.peer_mac = "AA:BB:CC:DD:EE:FF"

        s_srv, s_cli = socket.socketpair()
        try:
            d.rfcomm_sock = s_srv
            with mock.patch.object(mod.time, "sleep"):
                d._close_rfcomm(send_stop=True, stop_reason="retry_reset")
            self.assertEqual(s_cli.recv(256), b'{"cmd":"stop","reason":"retry_reset"}\n')
        finally:
            s_cli.close()

        s_srv2, s_cli2 = socket.socketpair()
        try:
            d.rfcomm_sock = s_srv2
            with mock.patch.object(mod.time, "sleep"):
                d._close_rfcomm(send_stop=True)
            self.assertEqual(s_cli2.recv(256), b'{"cmd":"stop"}\n')
        finally:
            s_cli2.close()

    def test_p2p_failed_exhausted_logs_reason_diag_and_retry_reset(self) -> None:
        d = object.__new__(mod.NetShareDaemon)
        d.lock = threading.RLock()
        d.shutting_down = False
        d.mode = "auto"
        d.state = "advertising"
        d.freq = 2462
        d.requested_freq = 2462
        d.last_wlp_5g_freq = None
        d.failed_freqs = {}
        sock = mock.Mock()
        d.rfcomm_sock = sock
        d._teardown_session = mock.Mock()
        d._log_ap_exhausted_diagnostics = mock.Mock()

        logged: list[str] = []
        with mock.patch.object(mod, "get_wlp1s0_freq", return_value=None), mock.patch.object(
            mod, "get_ap_allowed_5g_freqs", return_value=set()
        ), mock.patch.object(mod, "log", side_effect=logged.append), mock.patch.object(
            mod.GLib, "timeout_add_seconds"
        ) as timeout_add:
            d._handle_peer_p2p_failed(
                sock,
                "AA:BB:CC:DD:EE:FF",
                2462,
                0,
                reason="ERR: timed out waiting for 192.168.49.x",
            )

        self.assertTrue(any("reason=ERR: timed out waiting for 192.168.49.x" in line for line in logged))
        d._log_ap_exhausted_diagnostics.assert_called_once()
        d._teardown_session.assert_called_once_with(send_stop=True, keep_bt_on=True, stop_reason="retry_reset")
        timeout_add.assert_called_once()

    def test_log_ap_exhausted_diagnostics_formats_compact_snapshot(self) -> None:
        d = object.__new__(mod.NetShareDaemon)

        def fake_run(cmd, check=False, timeout=10.0):
            if cmd == ["iw", "dev", "p2p0", "info"]:
                return mock.Mock(
                    returncode=0,
                    stdout="Interface p2p0\n\ttype AP\n\tchannel 11 (2462 MHz), width: 20 MHz\n\ttxpower 20.00 dBm\n",
                    stderr="",
                )
            if cmd == ["iw", "dev", "p2p0", "station", "dump"]:
                return mock.Mock(returncode=0, stdout="", stderr="")
            if cmd == ["iw", "dev", "wlp1s0", "info"]:
                return mock.Mock(returncode=0, stdout="Interface wlp1s0\n\ttype managed\n", stderr="")
            if cmd == ["iw", "reg", "get"]:
                return mock.Mock(
                    returncode=0,
                    stdout="global\ncountry CN: DFS-FCC\nphy#0 (self-managed)\ncountry CN: DFS-FCC\n",
                    stderr="",
                )
            if cmd == ["dmesg", "-T"]:
                return mock.Mock(
                    returncode=0,
                    stdout=(
                        "[Mon Dec 14 09:19:08 2026] PM: suspend exit\n"
                        "[Mon Dec 14 09:19:08 2026] ath12k_wifi7_pci 0000:01:00.0: dp_tx: failed to find the peer with peer_id 5\n"
                        "[Mon Dec 14 09:19:08 2026] ath12k_wifi7_pci 0000:01:00.0: chip_id 0x2\n"
                    ),
                    stderr="",
                )
            return mock.Mock(returncode=1, stdout="", stderr="")

        logged: list[str] = []
        with mock.patch.object(mod, "run_cmd", side_effect=fake_run), mock.patch.object(
            mod, "log", side_effect=logged.append
        ):
            d._log_ap_exhausted_diagnostics()

        self.assertEqual(len(logged), 2)
        self.assertIn("sta=0", logged[0])
        self.assertIn("country CN: DFS-FCC", logged[0])
        self.assertIn("chip_id 0x2", logged[1])
        self.assertNotIn("dp_tx: failed to find the peer", logged[1])


if __name__ == "__main__":
    unittest.main(verbosity=2)

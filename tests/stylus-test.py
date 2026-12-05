#!/usr/bin/python3
"""Offline unit and syntax tests for opd2413-stylus."""

from __future__ import annotations

import importlib.machinery
import importlib.util
from pathlib import Path
import py_compile
import tempfile
import unittest

REPO = Path(__file__).resolve().parent.parent


def load_module(name: str, path: Path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


stylus_daemon = load_module("stylus_daemon", REPO / "stylus/libexec/stylus-daemon")
stylus_notifier = load_module("stylus_notifier", REPO / "stylus/libexec/stylus-notifier")
opd_stylus = load_module("opd_stylus", REPO / "stylus/bin/opd-stylus")


class StylusHelperTests(unittest.TestCase):
    def test_parse_mac_hex(self) -> None:
        self.assertEqual(stylus_daemon.parse_mac_hex("aabbcc112233\n"), "AA:BB:CC:11:22:33")
        self.assertEqual(stylus_daemon.parse_mac_hex("000000000000"), "")
        self.assertEqual(stylus_daemon.parse_mac_hex("INVALID"), "")
        self.assertEqual(stylus_daemon.parse_mac_hex("AABBCC11223"), "")

    def test_bluetooth_helpers(self) -> None:
        self.assertTrue(stylus_daemon.mac_matches_pen_oui("C0:87:06:11:22:33"))
        self.assertTrue(stylus_daemon.mac_matches_pen_oui("f8-6f-de-aa-bb-cc"))
        self.assertFalse(stylus_daemon.mac_matches_pen_oui("11:22:33:44:55:66"))
        self.assertFalse(stylus_daemon.mac_matches_pen_oui(""))

        self.assertTrue(stylus_daemon.is_in_progress_error(RuntimeError("org.bluez.Error.InProgress: Operation already in progress")))
        self.assertFalse(stylus_daemon.is_in_progress_error(RuntimeError("org.bluez.Error.Failed")))

        self.assertEqual(stylus_daemon.parse_gatt_battery_bytes(b"\x57"), 87)
        self.assertEqual(stylus_daemon.parse_gatt_battery_bytes([100]), 100)
        self.assertEqual(stylus_daemon.parse_gatt_battery_bytes([101]), -1)
        self.assertEqual(stylus_daemon.parse_gatt_battery_bytes(b""), -1)

    def test_button_action_and_keymap(self) -> None:
        self.assertEqual(stylus_daemon.parse_key_combo("E"), [18])
        self.assertEqual(stylus_daemon.parse_key_combo("z+ctrl+shift"), [29, 42, 44])
        self.assertIsNone(stylus_daemon.parse_key_combo("unknownkey"))
        self.assertIsNone(stylus_daemon.parse_key_combo(""))

        self.assertEqual(stylus_daemon.normalize_button_action("eraser"), (True, "key:e", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("undo"), (True, "key:ctrl+z", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("screenshot"), (True, "cmd:spectacle -r", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("disabled"), (True, "disabled", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("passthrough"), (True, "passthrough", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("key:Ctrl+Shift+Z"), (True, "key:ctrl+shift+z", "ok"))
        self.assertEqual(stylus_daemon.normalize_button_action("cmd:echo ok"), (True, "cmd:echo ok", "ok"))
        self.assertFalse(stylus_daemon.normalize_button_action("key:badkey")[0])
        self.assertFalse(stylus_daemon.normalize_button_action("cmd:")[0])
        self.assertFalse(stylus_daemon.normalize_button_action("invalid")[0])

    def test_is_stylus_hid_device(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bt_pen = root / "event11"
            (bt_pen / "device/id").mkdir(parents=True)
            (bt_pen / "device/name").write_text("OnePlus Pencil\n")
            (bt_pen / "device/id/bustype").write_text("0005\n")
            self.assertTrue(stylus_daemon.is_stylus_hid_device(bt_pen))

            spi_pen = root / "event3"
            (spi_pen / "device/id").mkdir(parents=True)
            (spi_pen / "device/name").write_text("NVTCapacitivePen\n")
            (spi_pen / "device/id/bustype").write_text("001c\n")
            self.assertFalse(stylus_daemon.is_stylus_hid_device(spi_pen))

            vkey = root / "event12"
            (vkey / "device/id").mkdir(parents=True)
            (vkey / "device/name").write_text(stylus_daemon.VIRTUAL_KBD_NAME + "\n")
            (vkey / "device/id/bustype").write_text("0005\n")
            self.assertFalse(stylus_daemon.is_stylus_hid_device(vkey))

    def test_is_charging_state(self) -> None:
        self.assertFalse(stylus_daemon.is_charging_state(False, 50, 200))
        self.assertTrue(stylus_daemon.is_charging_state(True, 65, 0))
        self.assertFalse(stylus_daemon.is_charging_state(True, 100, 10))
        self.assertTrue(stylus_daemon.is_charging_state(True, -1, 150))
        self.assertTrue(stylus_daemon.is_charging_state(True, -1, -1))

    def test_choose_effective_battery_priority(self) -> None:
        self.assertEqual(
            stylus_daemon.choose_effective_battery(True, True, 88, 80, 75),
            (88, "bluetooth"),
        )
        self.assertEqual(
            stylus_daemon.choose_effective_battery(True, False, 88, 82, 75),
            (82, "coil"),
        )
        self.assertEqual(
            stylus_daemon.choose_effective_battery(False, False, -1, -1, 74),
            (74, "digitizer"),
        )
        self.assertEqual(
            stylus_daemon.choose_effective_battery(False, False, 60, -1, -1),
            (60, "bluetooth_cached"),
        )
        self.assertEqual(
            stylus_daemon.choose_effective_battery(False, False, -1, -1, -1),
            (-1, "none"),
        )

    def test_normalize_config_update(self) -> None:
        self.assertEqual(stylus_daemon.normalize_config_update("pen_scan", "on"), (True, True, "ok"))
        self.assertEqual(stylus_daemon.normalize_config_update("pen_mode", "MAXEYE2"), (True, "maxeye2", "ok"))
        self.assertFalse(stylus_daemon.normalize_config_update("pen_mode", "bogus")[0])
        self.assertEqual(stylus_daemon.normalize_config_update("palm_reject", "1"), (True, "strict", "ok"))
        self.assertEqual(stylus_daemon.normalize_config_update("palm_reject", "smart"), (True, "smart", "ok"))
        self.assertEqual(stylus_daemon.normalize_config_update("pen_jitter_level", "default"), (True, -1, "ok"))
        self.assertEqual(stylus_daemon.normalize_config_update("pen_jitter_level", "120"), (True, 120, "ok"))
        self.assertFalse(stylus_daemon.normalize_config_update("pen_jitter_level", "300")[0])

    def test_daemon_sysfs_mock_sync_and_persistence(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            state_dir = root / "state"
            cps_dev = root / "cps/3-0041"
            nvt_dev = root / "nvt/spi0.0"
            cps_dev.mkdir(parents=True)
            nvt_dev.mkdir(parents=True)

            (cps_dev / "present").write_text("1\n")
            (cps_dev / "pen_address").write_text("AABBCCDDEEFF\n")
            (cps_dev / "pen_soc").write_text("72\n")
            (cps_dev / "tx_voltage").write_text("5000\n")
            (cps_dev / "tx_current").write_text("120\n")
            (cps_dev / "fw_version").write_text("0x011e\n")

            for attr, val in [
                ("pen_scan", "1"),
                ("pen_mode", "havon"),
                ("pen_palm_reject", "0"),
                ("pen_jitter_level", "-1"),
                ("touch_sensitive_level", "-1"),
                ("touch_smooth_level", "-1"),
                ("pen_battery", "73"),
            ]:
                (nvt_dev / attr).write_text(val + "\n")

            d = stylus_daemon.StylusDaemon(None, state_dir=state_dir, cps_dir=root / "cps", nvt_dir=root / "nvt")
            ok, _ = d.set_config("palm_reject", "strict")
            self.assertTrue(ok)
            self.assertEqual((nvt_dev / "pen_palm_reject").read_text().strip(), "1")

            d.sync_from_sysfs(emit_initial=False)
            st = d.get_status_dict()
            self.assertTrue(st["docked"])
            self.assertTrue(st["charging"])
            self.assertEqual(st["pen_address"], "AA:BB:CC:DD:EE:FF")
            self.assertEqual(st["battery"], 72)
            self.assertEqual(st["battery_source"], "coil")

            # Reload from persisted config/state
            d2 = stylus_daemon.StylusDaemon(None, state_dir=state_dir, cps_dir=root / "cps", nvt_dir=root / "nvt")
            self.assertEqual(d2.config["palm_reject"], "strict")
            self.assertEqual(d2.last_pen_address, "AA:BB:CC:DD:EE:FF")

    def test_notification_formatting(self) -> None:
        t, b, icon = stylus_notifier.format_dock_notification(True, 65, True, "OnePlus Stylo 2", True)
        self.assertIn("已吸附", t)
        self.assertIn("65%", b)
        self.assertIn("蓝牙已连接", b)
        self.assertEqual(icon, "battery-good-charging")

        t2, b2, icon2 = stylus_notifier.format_dock_notification(True, 100, False, "", False)
        self.assertIn("已充满", b2)
        self.assertEqual(icon2, "battery-full-charged")

        t3, b3, icon3 = stylus_notifier.format_dock_notification(False, 50, False, "OnePlus Stylo 2", True)
        self.assertIn("已取下", t3)
        self.assertIn("50%", b3)
        self.assertEqual(icon3, "input-tablet")

    def test_pressure_curve_and_kcminputrc_update(self) -> None:
        self.assertEqual(opd_stylus.validate_pressure_curve("soft"), "0,0;0.25,0.55;0.6,0.85;1,1;")
        self.assertEqual(opd_stylus.validate_pressure_curve("0,0; 0.5,0.7; 1,1"), "0,0;0.5,0.7;1,1;")
        self.assertIsNone(opd_stylus.validate_pressure_curve("0,0;0.8,0.5;0.2,0.9;1,1"))
        self.assertIsNone(opd_stylus.validate_pressure_curve("bad"))

        with tempfile.TemporaryDirectory() as td:
            rc = Path(td) / "kcminputrc"
            rc.write_text("[Mouse]\nX11=1\n")
            opd_stylus.update_kcminputrc_pressure_curve(rc, "0,0;0.25,0.55;0.6,0.85;1,1;")
            content = rc.read_text()
            self.assertIn("[Libinput][0][0][NVTCapacitivePen]\nPressureCurve=0,0;0.25,0.55;0.6,0.85;1,1;", content)
            # Update in-place without duplicating section
            opd_stylus.update_kcminputrc_pressure_curve(rc, "0,0;1,1;")
            content2 = rc.read_text()
            self.assertEqual(content2.count("[Libinput][0][0][NVTCapacitivePen]"), 1)
            self.assertIn("PressureCurve=0,0;1,1;", content2)

    def test_cli_parser_subcommands(self) -> None:
        parser = opd_stylus.build_parser()
        args_pair = parser.parse_args(["pair"])
        self.assertEqual(args_pair.cmd, "pair")
        args_gatt = parser.parse_args(["gatt", "--json"])
        self.assertEqual(args_gatt.cmd, "gatt")
        self.assertTrue(args_gatt.json)
        args_btn = parser.parse_args(["button", "undo"])
        self.assertEqual(args_btn.cmd, "button")
        self.assertEqual(args_btn.action, "undo")
        args_gui = parser.parse_args(["gui"])
        self.assertEqual(args_gui.cmd, "gui")

    def test_scripts_compile_and_udev_rules(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            for idx, rel in enumerate((
                "stylus/libexec/stylus-daemon",
                "stylus/libexec/stylus-notifier",
                "stylus/bin/opd-stylus",
                "stylus/bin/opd-pen",
            )):
                py_compile.compile(str(REPO / rel), cfile=str(Path(td) / f"{idx}.pyc"), doraise=True)
        rules = (REPO / "stylus/udev/81-opd2413-stylus.rules").read_text()
        self.assertIn("LIBINPUT_DEVICE_GROUP", rules)
        self.assertIn("NVTCapacitiveTouchScreen", rules)
        self.assertIn("NVTCapacitivePen", rules)
        desktop = (REPO / "stylus/desktop/opd-pen.desktop").read_text()
        self.assertIn("Name=OPD Pen", desktop)
        tray_desktop = (REPO / "stylus/desktop/opd-pen-tray.desktop").read_text()
        self.assertIn("Exec=/usr/bin/opd-pen --tray", tray_desktop)
        self.assertIn("OnlyShowIn=KDE;", tray_desktop)

    def test_tray_state_selection_and_svg_icons(self) -> None:
        import os
        import xml.etree.ElementTree as ET
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        gui_mod = load_module("opd_pen_tray", REPO / "stylus/bin/opd-pen")

        icon, tip, key = gui_mod.select_tray_state({"docked": True, "charging": True, "battery": 65, "tx_voltage_mv": 8000, "tx_current_ma": 180})
        self.assertEqual((icon, key), ("opd-pen-charging-symbolic", "charging"))
        self.assertIn("65%", tip)

        icon, tip, key = gui_mod.select_tray_state({"docked": True, "charging": False, "battery": 100})
        self.assertEqual((icon, key), ("opd-pen-full-symbolic", "full"))
        self.assertIn("100%", tip)

        icon, tip, key = gui_mod.select_tray_state({"docked": False, "bt_connected": True, "battery": 12})
        self.assertEqual((icon, key), ("opd-pen-low-symbolic", "low"))
        self.assertIn("12%", tip)

        icon, tip, key = gui_mod.select_tray_state({"docked": False, "bt_connected": True, "battery": 95, "config": {"button_action": "key:ctrl+z"}})
        self.assertEqual((icon, key), ("opd-pen-connected-symbolic", "connected"))
        self.assertIn("ctrl+z", tip)

        icon, _tip, key = gui_mod.select_tray_state({"docked": False, "bt_connected": False})
        self.assertEqual((icon, key), ("opd-pen-disconnected-symbolic", "disconnected"))

        self.assertEqual(gui_mod.sni_status_for_state("disconnected"), "Passive")
        self.assertEqual(gui_mod.sni_status_for_state("connected"), "Active")
        self.assertEqual(gui_mod.sni_status_for_state("charging"), "Active")
        self.assertEqual(gui_mod.sni_status_for_state("full"), "Active")
        self.assertEqual(gui_mod.sni_status_for_state("low"), "NeedsAttention")
        self.assertEqual(gui_mod.split_tooltip("OPD Pen · 蓝牙已连接\n侧键绑定: key:e"), ("OPD Pen", "蓝牙已连接 · 侧键绑定: key:e"))

        items = gui_mod.build_dbusmenu_items("OPD Pen · 100%", "strict", "key:ctrl+z")
        self.assertEqual(items[gui_mod.MENU_ID_PALM_STRICT]["props"]["toggle-state"].unpack(), 1)
        self.assertEqual(items[gui_mod.MENU_ID_BTN_UNDO]["props"]["toggle-state"].unpack(), 1)
        layout = gui_mod.build_dbusmenu_layout_variant(items, 0, -1, [])
        reply = gui_mod.GLib.Variant.new_tuple(gui_mod.GLib.Variant.new_uint32(2), layout)
        rev_val, tree_tuple = reply.unpack()
        self.assertEqual(rev_val, 2)
        root_id, _root_props, children = tree_tuple
        self.assertEqual(root_id, 0)
        self.assertGreaterEqual(len(children), 6)

        for name in (
            "opd-pen-charging-symbolic.svg",
            "opd-pen-connected-symbolic.svg",
            "opd-pen-disconnected-symbolic.svg",
            "opd-pen-full-symbolic.svg",
            "opd-pen-low-symbolic.svg",
        ):
            svg_path = REPO / "stylus/icons/status" / name
            self.assertTrue(svg_path.is_file(), f"missing {svg_path}")
            txt = svg_path.read_text()
            self.assertIn("ColorScheme-Text", txt)
            ET.fromstring(txt)

    def test_gui_widgets_offscreen_smoke(self) -> None:
        import os
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        gui_mod = load_module("opd_pen", REPO / "stylus/bin/opd-pen")
        app = gui_mod.QtWidgets.QApplication.instance() or gui_mod.QtWidgets.QApplication([])
        canvas = gui_mod.StylusCanvasWidget()
        wave = gui_mod.PressureWaveWidget()
        compass = gui_mod.TiltCompassWidget()
        wave.push_sample(0.5)
        compass.set_tilt(-15.0, 22.0)
        self.assertIsNotNone(app)
        self.assertIsNotNone(canvas)


if __name__ == "__main__":
    unittest.main(verbosity=2)

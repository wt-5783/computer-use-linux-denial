import importlib.machinery
import importlib.util
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "lib"))
import denial_bridge as common


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, loader))
    loader.exec_module(m)
    return m


wm = load("wm_native_test", ROOT / "bin/denial-wm")
shim = load("shim_native_test", ROOT / "bin/niri")
dbus = load("dbus_native_test", ROOT / "bin/denial-mcp-dbus")


def state():
    return {
        "version": 1,
        "backend": "denial-native-plugin",
        "locked": False,
        "overlay": False,
        "focus_known": True,
        "focused_window_id": 71,
        "outputs": [
            {
                "monitor_id": 36,
                "name": "DSI-1",
                "scale": 1.75,
                "x": 0,
                "y": 0,
                "width": 1742,
                "height": 1161,
                "active_workspace": 3,
            }
        ],
        "windows": [
            {
                "id": 71,
                "app_id": "fixture",
                "title": "same",
                "monitor_id": 36,
                "workspace_id": 3,
                "minimized": False,
                "bounds": {"x": 20, "y": 40, "width": 400, "height": 300},
            },
            {
                "id": 72,
                "app_id": "fixture",
                "title": "same",
                "monitor_id": 36,
                "workspace_id": 3,
                "minimized": True,
                "bounds": {"x": 100, "y": 100, "width": 400, "height": 300},
            },
        ],
    }


class Native(unittest.TestCase):
    def test_focus_no_keys_no_capture(self):
        with (
            patch.object(wm, "native_state", return_value=state()),
            patch.object(wm, "activity", return_value={"locked": False}),
            patch.object(wm, "send_chord") as keys,
            patch.object(wm, "capture_many") as capture,
        ):
            r = wm.resolve_focus(force=True)
            self.assertEqual(r["focused"], "native:71")
            self.assertEqual(r["method"], "native-activation-stream")
            keys.assert_not_called()
            capture.assert_not_called()

    def test_unknown_native_focus_does_not_fall_back_to_maximize(self):
        s = state()
        s["focus_known"] = False
        s["focused_window_id"] = None
        with (
            patch.object(wm, "native_state", return_value=s),
            patch.object(wm, "activity", return_value={"locked": False}),
            patch.object(wm, "send_chord") as keys,
        ):
            self.assertIsNone(wm.resolve_focus()["focused"])
            keys.assert_not_called()

    def test_native_absence_does_not_probe_by_default(self):
        with (
            patch.object(wm, "native_state", return_value=None),
            patch.object(wm, "list_toplevels", return_value=[{"identifier": "a"}]),
            patch.object(wm, "activity", return_value={"locked": False}),
            patch.object(wm, "live_outputs", return_value=([], 1)),
            patch.object(wm, "load_state", return_value={}),
            patch.object(wm, "x11_focus_identity", return_value=None),
            patch.dict(wm.os.environ, {"DENIAL_BRIDGE_ALLOW_FOCUS_PROBE": "0"}),
            patch.object(wm, "send_chord") as send,
        ):
            r = wm.resolve_focus(force=True)
            self.assertEqual(r["method"], "native-unavailable")
            send.assert_not_called()

    def test_shell_overlay_clears_focus(self):
        with patch.object(
            common,
            "activity",
            return_value={"locked": False, "shell_captures_keyboard": True},
        ):
            self.assertTrue(
                all(not w["focused"] for w in common.native_window_infos(state()))
            )

    def test_desktop_pixel_conversion_and_duplicate_identity(self):
        with patch.object(common, "activity", return_value={"locked": False}):
            rows = common.native_window_infos(state())
        self.assertEqual(
            rows[0]["bounds"], {"x": 35, "y": 70, "width": 700, "height": 525}
        )
        self.assertEqual([w["window_id"] for w in rows], [71, 72])
        self.assertTrue(rows[1]["hidden"])

    def test_native_niri_workspace_geometry(self):
        with patch.object(shim.wm, "activity", return_value={"locked": False}):
            wins = shim.native_niri_windows(state())
        self.assertEqual(wins[0]["workspace_id"], 579)
        self.assertEqual(wins[0]["denial_workspace_id"], 3)
        self.assertTrue(wins[0]["is_focused"])
        self.assertTrue(wins[1]["is_minimized"])

    def test_native_focus_command_checks_acknowledgement(self):
        with (
            patch.object(wm, "ensure_input_allowed"),
            patch.object(wm, "native_call", return_value=state()) as call,
        ):
            r = wm.focus_window("native:71")
            self.assertTrue(r["ok"])
            call.assert_called_once_with("focus", id=71)

    def test_dbus_move_converts_pixels(self):
        with (
            patch.object(dbus, "native_state", return_value=state()),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call", return_value=state()) as call,
        ):
            self.assertTrue(dbus.dispatch("MoveWindow", (71, 350, 175)).unpack()[0])
            call.assert_called_once_with("configure", id=71, x=200, y=100)

    def test_dbus_resize_converts_pixels(self):
        with (
            patch.object(dbus, "native_state", return_value=state()),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call", return_value=state()) as call,
        ):
            dbus.dispatch("ResizeWindow", (71, 700, 525))
            call.assert_called_once_with("configure", id=71, width=400, height=300)

    def test_negative_size_rejected(self):
        with (
            patch.object(dbus, "native_state", return_value=state()),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call") as call,
        ):
            with self.assertRaises(ValueError):
                dbus.dispatch("ResizeWindow", (71, -1, 525))
            call.assert_not_called()

    def test_closed_id_rejected(self):
        with (
            patch.object(dbus, "native_state", return_value=state()),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call") as call,
        ):
            with self.assertRaisesRegex(ValueError, "unknown/closed"):
                dbus.dispatch("MoveWindow", (99, 1, 1))
            call.assert_not_called()

    def test_locked_input_rejected(self):
        s = state()
        s["locked"] = True
        with (
            patch.object(dbus, "native_state", return_value=s),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call") as call,
        ):
            with self.assertRaises(RuntimeError):
                dbus.dispatch("MoveWindow", (71, 1, 1))
            call.assert_not_called()

    def test_mixed_scale_not_guessed(self):
        s = state()
        s["outputs"].append({"scale": 2})
        with (
            patch.object(dbus, "native_state", return_value=s),
            patch.object(dbus, "ensure_input_allowed"),
            patch.object(dbus, "native_call") as call,
        ):
            with self.assertRaisesRegex(RuntimeError, "mixed-scale"):
                dbus.dispatch("MoveWindow", (71, 1, 1))
            call.assert_not_called()

    def test_focus_on_hidden_workspace_cleared(self):
        s = state()
        s["outputs"][0]["active_workspace"] = 4
        self.assertIsNone(common.native_focused_id(s))

    def test_minimized_focus_cleared(self):
        s = state()
        s["windows"][0]["minimized"] = True
        self.assertIsNone(common.native_focused_id(s))

    def test_pinned_window_can_stay_focused_across_workspaces(self):
        s = state()
        s["outputs"][0]["active_workspace"] = 4
        s["windows"][0]["pinned"] = True
        self.assertEqual(common.native_focused_id(s), 71)

    def test_native_workspaces_are_actual_indices(self):
        with patch.object(
            shim,
            "denial_call",
            return_value={"document": json.dumps({"layout": {"workspaceCount": 4}})},
        ):
            rows = shim.native_niri_workspaces(state())
        self.assertEqual([w["idx"] for w in rows], [1, 2, 3, 4])
        self.assertEqual([w["idx"] for w in rows if w["is_active"]], [3])

    def test_compositor_windows_enriches_pid_client_type_and_hot_reload_focus(self):
        s = state()
        s["focus_known"] = False
        s["focused_window_id"] = None
        meta = {
            71: {"id": "71", "pid": 23610, "focused": True, "x11": False},
            72: {"id": "72", "pid": 10719, "focused": False, "x11": True},
        }
        with (
            patch.object(common, "activity", return_value={"locked": False}),
            patch.object(common, "compositor_windows_by_id", return_value=meta),
        ):
            rows = common.native_window_infos(s)
        self.assertEqual(rows[0]["pid"], 23610)
        self.assertEqual(rows[0]["client_type"], "wayland")
        self.assertTrue(rows[0]["focused"])
        self.assertEqual(rows[1]["pid"], 10719)
        self.assertEqual(rows[1]["client_type"], "x11")
        self.assertFalse(rows[1]["focused"])

    def test_overlay_clears_hot_reload_focus_fallback(self):
        s = state()
        s["focus_known"] = False
        s["focused_window_id"] = None
        meta = {71: {"id": "71", "pid": 23610, "focused": True, "x11": False}}
        with (
            patch.object(
                common,
                "activity",
                return_value={"locked": False, "shell_captures_keyboard": True},
            ),
            patch.object(common, "compositor_windows_by_id", return_value=meta),
        ):
            rows = common.native_window_infos(s)
        self.assertFalse(rows[0]["focused"])
        self.assertEqual(rows[0]["pid"], 23610)


if __name__ == "__main__":
    unittest.main()

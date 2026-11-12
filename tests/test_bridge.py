import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import random
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "lib"))


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    module = importlib.util.module_from_spec(
        importlib.util.spec_from_loader(name, loader)
    )
    loader.exec_module(module)
    return module


wm = load("wm_test", ROOT / "bin/denial-wm")
shim = load("shim_test", ROOT / "bin/niri")
ipc = load("ipc_test", ROOT / "bin/niri-ipcd")
import denial_bridge as common
from PIL import Image, ImageDraw


class Components(unittest.TestCase):
    def test_matches_legacy_detector(self):
        for seed in range(5):
            rng = random.Random(seed)
            im = Image.new("RGB", (800, 600), "#202020")
            d = ImageDraw.Draw(im)
            for _ in range(12):
                x, y = rng.randrange(600), rng.randrange(400)
                d.rectangle((x, y, x + 100, y + 100), outline="white", width=4)
            self.assertEqual(wm.detect_rects(im), wm.detect_rects_python(im))

    def test_tiny_and_bad_input(self):
        r = subprocess.run(
            [str(ROOT / "bin/denial-components"), "0", "4"],
            input=b"",
            capture_output=True,
        )
        self.assertEqual(r.returncode, 2)
        r = subprocess.run(
            [str(ROOT / "bin/denial-components"), "20", "20"],
            input=b"abc",
            capture_output=True,
        )
        self.assertEqual(r.returncode, 2)

    def test_template_registration(self):
        rng = random.Random(72)
        cap = Image.frombytes("RGB", (181, 153), rng.randbytes(181 * 153 * 3))
        screen = Image.new("RGB", (401, 297), "#161616")
        screen.paste(cap, (103, 61))
        result = wm.locate_content(screen, cap)
        self.assertEqual(result["rect"], [103, 61, 284, 214])
        self.assertLess(result["score"], 0.01)

    def test_uniform_content_is_ambiguous(self):
        cap = Image.new("RGB", (100, 100), "white")
        screen = Image.new("RGB", (400, 300), "white")
        self.assertLess(wm.locate_content(screen, cap)["margin"], 1.5)


class Focus(unittest.TestCase):
    def setUp(self):
        self.native_patch = patch.object(wm, "native_state", return_value=None)
        self.native_patch.start()
        self.env_patch = patch.dict(
            os.environ, {"DENIAL_BRIDGE_ALLOW_FOCUS_PROBE": "1"}
        )
        self.env_patch.start()

    def tearDown(self):
        self.native_patch.stop()
        self.env_patch.stop()

    def setup_oracle(self, sizes):
        tls = [{"identifier": "a"}, {"identifier": "b"}]
        return [
            patch.object(wm, "list_toplevels", return_value=tls),
            patch.object(
                wm, "activity", return_value={"locked": False, "input_idle_ms": 300}
            ),
            patch.object(wm, "live_outputs", return_value=([], 1)),
            patch.object(wm, "load_state", return_value={}),
            patch.object(wm, "save_state"),
            patch.object(wm, "shortcut_keys", return_value=[125, 17]),
            patch.object(wm, "send_chord"),
            patch.object(wm.time, "sleep"),
            patch.object(wm, "capture_many", side_effect=sizes),
            patch.object(wm, "x11_focus_identity", return_value=None),
        ]

    def oracle(self, sizes, expect):
        import contextlib

        with contextlib.ExitStack() as stack:
            mocks = [stack.enter_context(p) for p in self.setup_oracle(sizes)]
            r = wm.resolve_focus(force=True)
            self.assertEqual(r["focused"], expect)
            self.assertEqual(mocks[6].call_count, 2)

    def test_identical_windows_distinguished_by_size_change(self):
        same = {"a": (600, 400), "b": (600, 400)}
        self.oracle([same, {"a": (1000, 700), "b": (600, 400)}, same], "a")

    def test_no_change_is_unknown(self):
        same = {"a": (600, 400), "b": (600, 400)}
        self.oracle([same, same, same], None)

    def test_two_changes_is_unknown(self):
        same = {"a": (600, 400), "b": (600, 400)}
        self.oracle([same, {"a": (1000, 700), "b": (1000, 700)}, same], None)

    def test_unrestored_is_unknown(self):
        same = {"a": (600, 400), "b": (600, 400)}
        different = {"a": (1000, 700), "b": (600, 400)}
        self.oracle([same, different, different], None)

    def test_exception_restores_toggle(self):
        import contextlib

        with contextlib.ExitStack() as stack:
            mocks = [
                stack.enter_context(p)
                for p in self.setup_oracle(
                    [{"a": (1, 2)}, RuntimeError("capture died")]
                )
            ]
            with self.assertRaisesRegex(RuntimeError, "capture died"):
                wm.resolve_focus(force=True)
            self.assertEqual(mocks[6].call_count, 2)

    def test_locked_never_toggles(self):
        with (
            patch.object(wm, "list_toplevels", return_value=[{"identifier": "a"}]),
            patch.object(wm, "activity", return_value={"locked": True}),
            patch.object(wm, "live_outputs", return_value=([], 1)),
            patch.object(wm, "load_state", return_value={}),
            patch.object(wm, "save_state"),
            patch.object(wm, "send_chord") as send,
        ):
            self.assertIsNone(wm.resolve_focus()["focused"])
            send.assert_not_called()

    def test_x11_input_focus_needs_no_oracle(self):
        with (
            patch.object(wm, "list_toplevels", return_value=[{"identifier": "a"}]),
            patch.object(wm, "activity", return_value={"locked": False}),
            patch.object(wm, "live_outputs", return_value=([], 1)),
            patch.object(wm, "load_state", return_value={}),
            patch.object(wm, "x11_focus_identity", return_value="a"),
            patch.object(wm, "send_chord") as send,
        ):
            result = wm.resolve_focus()
            self.assertEqual(result["focused"], "a")
            self.assertEqual(result["method"], "x11-input-focus")
            send.assert_not_called()

    def test_manual_input_invalidates_focus_cache(self):
        tls = [{"identifier": "a"}]
        st = {
            "focus_observation": {
                "mono": time.monotonic() - 0.5,
                "idle": 1.0,
                "ids": ["a"],
                "output_serial": 1,
            }
        }
        self.assertTrue(common.focus_cache_valid(st, tls, {"input_idle_ms": 1600}, 1))
        self.assertFalse(common.focus_cache_valid(st, tls, {"input_idle_ms": 100}, 1))
        self.assertFalse(common.focus_cache_valid(st, tls, {"input_idle_ms": 1600}, 2))

    def test_workspace_scan_returns_to_origin(self):
        with (
            patch.object(wm, "live_outputs", return_value=([{}], 1)),
            patch.object(
                wm,
                "denial_call",
                return_value={
                    "document": json.dumps(
                        {"layout": {"workspaceCount": 4, "workspacesEnabled": True}}
                    )
                },
            ),
            patch.object(wm, "shortcut_keys", return_value=[125, 106]),
            patch.object(wm, "ensure_input_allowed"),
            patch.object(wm, "send_chord") as send,
            patch.object(wm.time, "sleep"),
            patch.object(wm, "resolve_focus", return_value={"focused": None}),
            patch.object(wm, "switcher_focus", return_value=False),
            patch.object(wm, "load_state", return_value={}),
            patch.object(wm, "save_state"),
        ):
            self.assertFalse(wm.scan_focus("missing"))
            self.assertEqual(send.call_count, 4)


class Transport(unittest.TestCase):
    def test_standard_unit_request(self):
        with patch.object(ipc, "run_shim", return_value="[]"):
            self.assertEqual(ipc.handle("Windows"), {"Ok": {"Windows": []}})
            self.assertEqual(ipc.handle({"Windows": None}), {"Ok": {"Windows": []}})

    def test_action_reply_shape(self):
        with patch.object(ipc, "run_shim", return_value="Handled"):
            self.assertEqual(
                ipc.handle({"Action": {"FocusWindow": {"id": 3}}}), {"Ok": "Handled"}
            )

    def test_reject_invalid_requests(self):
        for value in [
            [],
            3,
            {},
            {"a": 1, "b": 2},
            {"Action": {"FocusWindow": {"id": True}}},
        ]:
            self.assertIn("Err", ipc.handle(value))

    def test_stable_ids_preserved_and_safe_for_js(self):
        self.assertEqual(
            common.stable_id("vOCl9WQEjYAFinKrvfkr3tX6jed1QW6O"), 23853504360059
        )
        self.assertLess(common.stable_id("abc"), 2**53)

    def test_output_protocol_and_normalized_origin(self):
        output = {
            "name": "DSI-1",
            "monitor_id": 36,
            "x": -10,
            "y": 1029,
            "scale": 1.75,
            "logical_width": 1742,
            "logical_height": 1161,
            "current_mode": {"width": 3048, "height": 2032, "refresh_millihz": 60000},
        }
        with patch.object(shim, "live_outputs", return_value=([output], 1)):
            o = shim.output_reply()["DSI-1"]
            self.assertNotIn("output", o)
            self.assertEqual(o["logical"]["y"], 0)
            self.assertEqual(o["current_mode"], 0)

    def test_unavailable_pid_and_workspace_not_guessed(self):
        w = shim.niri_window(
            {"identifier": "abc", "_cap_size": [700, 350]}, None, [{"scale": 1.75}]
        )
        self.assertIsNone(w["pid"])
        self.assertIsNone(w["workspace_id"])
        self.assertEqual(w["layout"]["window_size"], [400, 200])
        self.assertIsNone(w["layout"]["tile_pos_in_workspace_view"])

    def test_mixed_scale_geometry_unknown(self):
        w = shim.niri_window(
            {"identifier": "abc", "rect": [1, 2, 100, 100], "_cap_size": [99, 98]},
            None,
            [{"scale": 1}, {"scale": 2}],
        )
        self.assertIsNone(w["layout"])

    def test_virtual_capture_view_maps_verified_geometry(self):
        outputs = [
            {
                "name": "DP-1",
                "monitor_id": 7,
                "x": -100,
                "y": 500,
                "logical_width": 200,
                "logical_height": 100,
                "scale": 2,
            }
        ]
        w = shim.niri_window(
            {"identifier": "a", "rect": [20, 10, 120, 90]}, "a", outputs
        )
        self.assertEqual(w["workspace_id"], 1000007)
        self.assertTrue(w["denial_virtual_view"])
        self.assertEqual(w["layout"]["tile_pos_in_workspace_view"], [10, 5])

    def test_socket_windows_uses_fast_enumeration(self):
        with patch.object(ipc, "run_shim", return_value="[]") as run:
            ipc.handle("Windows")
            self.assertIn("--metadata-only", run.call_args.args[0])

    def test_state_atomic_and_private(self):
        with (
            tempfile.TemporaryDirectory() as d,
            patch.object(common, "RUNTIME", Path(d)),
            patch.object(common, "STATE", Path(d) / "state.json"),
        ):
            common.save_state({"focus": "abc"})
            self.assertEqual(common.load_state(), {"focus": "abc"})
            self.assertEqual((Path(d) / "state.json").stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()

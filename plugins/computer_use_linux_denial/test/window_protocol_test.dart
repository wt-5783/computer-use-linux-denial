// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:computer_use_linux_denial/src/control_client.dart';
import 'package:computer_use_linux_denial/src/window_protocol.dart';

void _expect(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('$label: expected <$expected>, got <$actual>');
  }
}

void _expectThrows(void Function() fn, String label) {
  try {
    fn();
  } on Object {
    return;
  }
  throw StateError('$label: expected exception, but succeeded');
}

OutputSnapshot _output({
  int monitorId = 36,
  String name = 'DSI-1',
  double scale = 2.0,
  int activeWorkspace = 1,
  double x = 0,
  double y = 0,
  double width = 1524,
  double height = 1016,
}) => OutputSnapshot(
  monitorId: monitorId,
  name: name,
  scale: scale,
  activeWorkspace: activeWorkspace,
  bounds: LogicalRect(x: x, y: y, width: width, height: height),
);

WindowSnapshot _window({
  required int id,
  String title = 'App',
  String appId = 'org.example.App',
  int monitorId = 36,
  int workspaceId = 1,
  bool minimized = false,
  bool maximized = false,
  bool fullscreen = false,
  bool pinned = false,
  LogicalRect? bounds = const LogicalRect(
    x: 10,
    y: 34,
    width: 800,
    height: 600,
  ),
  LogicalRect? contentRect,
  LogicalRect? surfaceRect,
}) => WindowSnapshot(
  id: id,
  title: title,
  appId: appId,
  monitorId: monitorId,
  workspaceId: workspaceId,
  minimized: minimized,
  maximized: maximized,
  fullscreen: fullscreen,
  pinned: pinned,
  bounds: bounds,
  contentRect: contentRect,
  surfaceRect: surfaceRect,
);

void main() {
  // Rounding half away from zero.
  _expect(roundDesktopPixel(10.5), 11, 'positive half');
  _expect(roundDesktopPixel(-10.5), -11, 'negative half');
  _expect(roundDesktopPixel(10.4), 10, 'positive down');

  // Buffer bounds projection with CSD shadows.
  final csdBuffer = computeLogicalBufferBounds(
    frame: const LogicalRect(x: 100, y: 50, width: 800, height: 600),
    content: const LogicalRect(x: 24, y: 24, width: 800, height: 600),
    surface: const LogicalRect(x: 0, y: 0, width: 848, height: 648),
  );
  _expect(
    csdBuffer,
    const LogicalRect(x: 76, y: 26, width: 848, height: 648),
    'CSD shadow buffer projection',
  );

  // Buffer smaller than frame is rejected as null.
  _expect(
    computeLogicalBufferBounds(
      frame: const LogicalRect(x: 0, y: 0, width: 800, height: 600),
      content: const LogicalRect(x: 0, y: 0, width: 800, height: 600),
      surface: const LogicalRect(x: 0, y: 0, width: 400, height: 300),
    ),
    null,
    'smaller surface rejected',
  );

  // Window list payload: real PID, client_type, bounds, buffer_bounds,
  // on_active_workspace, duplicate titles with unique IDs.
  final snapshot = DesktopSnapshot(
    locked: false,
    overlayActive: false,
    focusKnown: true,
    focusedWindowId: 80,
    outputs: <OutputSnapshot>[_output(scale: 2.0, activeWorkspace: 1)],
    windows: <WindowSnapshot>[
      _window(
        id: 80,
        title: 'Same Title',
        appId: 'kitty',
        workspaceId: 1,
        bounds: const LogicalRect(x: 10, y: 34, width: 500, height: 400),
        contentRect: const LogicalRect(x: 0, y: 0, width: 500, height: 400),
        surfaceRect: const LogicalRect(x: 0, y: 0, width: 500, height: 400),
      ),
      _window(
        id: 81,
        title: 'Same Title',
        appId: 'kitty',
        workspaceId: 3,
        bounds: const LogicalRect(x: 10, y: 34, width: 500, height: 400),
      ),
      _window(
        id: 82,
        title: 'Pinned',
        appId: 'chat',
        workspaceId: 3,
        pinned: true,
        bounds: const LogicalRect(x: 20, y: 40, width: 300, height: 200),
      ),
    ],
  );
  final meta = <int, CompositorWindowMeta>{
    80: const CompositorWindowMeta(
      id: 80,
      pid: 1001,
      x11: false,
      focused: true,
    ),
    82: const CompositorWindowMeta(
      id: 82,
      pid: 2002,
      x11: true,
      focused: false,
    ),
  };

  final rows = buildWindowListPayload(snapshot, compositorMeta: meta);
  _expect(rows.length, 3, 'three windows emitted');
  _expect(rows[0]['window_id'], 80, 'first ID');
  _expect(rows[0]['pid'], 1001, 'wayland PID');
  _expect(rows[0]['client_type'], 'wayland', 'wayland client_type');
  _expect(rows[0]['focused'], true, 'active window focused');
  _expect(rows[0]['on_active_workspace'], true, 'ws 1 active');
  _expect((rows[0]['bounds'] as Map<String, int>)['width'], 1000, 'scaled w');
  _expect(
    (rows[0]['buffer_bounds'] as Map<String, int>)['x'],
    20,
    'scaled buffer x',
  );
  _expect(rows[1]['window_id'], 81, 'duplicate title distinct ID');
  _expect(rows[1]['on_active_workspace'], false, 'ws 3 inactive');
  _expect(rows[1]['focused'], false, 'ws 3 unfocused');
  _expect(rows[2]['on_active_workspace'], true, 'pinned window active');
  _expect(rows[2]['client_type'], 'x11', 'x11 client_type');

  // Lock and shell keyboard capture clear focus.
  final lockedRows = buildWindowListPayload(
    snapshot,
    compositorMeta: meta,
    activity: const CompositorSessionActivity(
      locked: false,
      shellCapturesKeyboard: true,
    ),
  );
  _expect(lockedRows[0]['focused'], false, 'shell overlay clears focus');

  // Hot-reload fallback uses compositor focused flag when focusKnown == false.
  final coldReloadSnapshot = DesktopSnapshot(
    locked: false,
    overlayActive: false,
    focusKnown: false,
    focusedWindowId: null,
    outputs: <OutputSnapshot>[_output()],
    windows: <WindowSnapshot>[_window(id: 80)],
  );
  _expect(
    resolveFocusedWindowId(coldReloadSnapshot, compositorMeta: meta),
    80,
    'cold reload falls back to compositor focused',
  );

  // Minimized or inactive workspace window cannot stay focused.
  final hiddenFocus = DesktopSnapshot(
    locked: false,
    overlayActive: false,
    focusKnown: true,
    focusedWindowId: 80,
    outputs: <OutputSnapshot>[_output(activeWorkspace: 1)],
    windows: <WindowSnapshot>[_window(id: 80, minimized: true)],
  );
  _expect(resolveFocusedWindowId(hiddenFocus), null, 'minimized focus cleared');

  // Mixed-scale outputs withhold bounds instead of guessing.
  final mixedScale = DesktopSnapshot(
    locked: false,
    overlayActive: false,
    focusKnown: true,
    focusedWindowId: 80,
    outputs: <OutputSnapshot>[
      _output(monitorId: 1, scale: 1.0),
      _output(monitorId: 2, scale: 2.0),
    ],
    windows: <WindowSnapshot>[_window(id: 80, monitorId: 1)],
  );
  _expect(uniformOutputScale(mixedScale.outputs), null, 'mixed scale null');
  _expect(
    buildWindowListPayload(mixedScale)[0]['bounds'],
    null,
    'mixed scale bounds null',
  );

  // Monitor layout payload.
  final monitors = buildMonitorLayoutPayload(<OutputSnapshot>[
    _output(monitorId: 36, scale: 2.0, width: 1524, height: 1016),
  ]);
  _expect(monitors.length, 1, 'one monitor');
  _expect(monitors[0]['index'], 36, 'monitor index');
  _expect(monitors[0]['width'], 3048, 'monitor desktop width');
  _expect(monitors[0]['height'], 2032, 'monitor desktop height');
  _expect(monitors[0]['primary'], true, 'primary monitor');

  // Move/resize coordinate math & validation.
  final moved = computeMoveTargetRect(
    currentFrame: const LogicalRect(x: 10, y: 20, width: 600, height: 400),
    desktopX: 200,
    desktopY: 100,
    scale: 2.0,
  );
  _expect(
    moved,
    const LogicalRect(x: 100, y: 50, width: 600, height: 400),
    'move scales desktop pixels to logical',
  );

  final resized = computeResizeTargetRect(
    currentFrame: const LogicalRect(x: 100, y: 50, width: 600, height: 400),
    desktopWidth: 1050,
    desktopHeight: 700,
    scale: 1.75,
  );
  _expect(
    resized,
    const LogicalRect(x: 100, y: 50, width: 600, height: 400),
    'resize scales desktop pixels to logical',
  );

  _expectThrows(
    () => computeResizeTargetRect(
      currentFrame: const LogicalRect(x: 0, y: 0, width: 200, height: 200),
      desktopWidth: 0,
      desktopHeight: 200,
      scale: 2.0,
    ),
    'zero width rejected',
  );
  _expectThrows(
    () => computeMoveTargetRect(
      currentFrame: const LogicalRect(x: 0, y: 0, width: 200, height: 200),
      desktopX: -20,
      desktopY: 0,
      scale: 2.0,
    ),
    'negative coordinate rejected',
  );
  _expectThrows(
    () => computeResizeTargetRect(
      currentFrame: const LogicalRect(x: 0, y: 0, width: 200, height: 200),
      desktopWidth: 40,
      desktopHeight: 200,
      scale: 2.0,
    ),
    'below 64 logical px rejected',
  );

  print('window_protocol_test: 31 checks passed');
}

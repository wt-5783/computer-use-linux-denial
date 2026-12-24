// SPDX-License-Identifier: GPL-3.0-or-later

/// Pure-Dart window geometry, focus resolution, and JSON protocol builders.
///
/// Kept free of Flutter / `dart:ui` imports so all protocol math and edge
/// cases can be verified with headless `dart` tests.
library;

import 'control_client.dart';

/// Minimum window dimension in logical pixels accepted by Denial.
const double kMinLogicalWindowExtent = 64.0;

/// Maximum scene coordinate extent in logical pixels accepted by Denial.
const double kMaxLogicalSceneExtent = 16384.0;

/// Immutable logical rectangle independent of `dart:ui`.
final class LogicalRect {
  const LogicalRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  double get right => x + width;
  double get bottom => y + height;

  bool get isValidPositive =>
      x.isFinite &&
      y.isFinite &&
      width.isFinite &&
      height.isFinite &&
      width > 0.0 &&
      height > 0.0;

  @override
  bool operator ==(Object other) =>
      other is LogicalRect &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);

  @override
  String toString() => 'LogicalRect($x, $y, $width, $height)';
}

/// Snapshot of one enabled logical display output.
final class OutputSnapshot {
  const OutputSnapshot({
    required this.monitorId,
    required this.name,
    required this.scale,
    required this.activeWorkspace,
    required this.bounds,
  });

  final int monitorId;
  final String name;
  final double scale;
  final int activeWorkspace;
  final LogicalRect bounds;
}

/// Snapshot of one user application window from Denial's Flutter SDK.
final class WindowSnapshot {
  const WindowSnapshot({
    required this.id,
    required this.title,
    required this.appId,
    required this.monitorId,
    required this.workspaceId,
    required this.minimized,
    required this.maximized,
    required this.fullscreen,
    required this.pinned,
    required this.bounds,
    this.contentRect,
    this.surfaceRect,
  });

  final int id;
  final String title;
  final String appId;
  final int monitorId;
  final int workspaceId;
  final bool minimized;
  final bool maximized;
  final bool fullscreen;
  final bool pinned;

  /// Visible frame geometry in logical scene coordinates.
  final LogicalRect? bounds;

  /// Client content geometry in surface-local coordinates, if available.
  final LogicalRect? contentRect;

  /// Full surface geometry (including client-drawn shadow) in surface-local
  /// coordinates, if available.
  final LogicalRect? surfaceRect;
}

/// Immutable desktop snapshot used to answer WindowControl D-Bus queries.
final class DesktopSnapshot {
  const DesktopSnapshot({
    required this.locked,
    required this.overlayActive,
    required this.focusKnown,
    required this.focusedWindowId,
    required this.windows,
    required this.outputs,
  });

  final bool locked;
  final bool overlayActive;
  final bool focusKnown;
  final int? focusedWindowId;
  final List<WindowSnapshot> windows;
  final List<OutputSnapshot> outputs;
}

/// Rounds a scaled desktop coordinate half-away-from-zero.
int roundDesktopPixel(double value) =>
    value >= 0 ? (value + 0.5).floor() : (value - 0.5).ceil();

/// Returns the single uniform output scale when all outputs share one positive
/// finite scale, or `null` when outputs are empty or mixed-scale.
double? uniformOutputScale(List<OutputSnapshot> outputs) {
  if (outputs.isEmpty) {
    return null;
  }
  final scales = <double>{};
  for (final output in outputs) {
    if (!output.scale.isFinite || output.scale <= 0.0) {
      return null;
    }
    scales.add(output.scale);
  }
  return scales.length == 1 ? scales.first : null;
}

/// Scales a logical rectangle to desktop integer pixel bounds.
Map<String, int> scaleRectToDesktopPixels(LogicalRect rect, double scale) =>
    <String, int>{
      'x': roundDesktopPixel(rect.x * scale),
      'y': roundDesktopPixel(rect.y * scale),
      'width': roundDesktopPixel(rect.width * scale),
      'height': roundDesktopPixel(rect.height * scale),
    };

/// Projects a window's surface rectangle (including CSD shadow) into logical
/// scene coordinates anchored on [frame] and [content].
LogicalRect? computeLogicalBufferBounds({
  required LogicalRect? frame,
  required LogicalRect? content,
  required LogicalRect? surface,
}) {
  if (frame == null || !frame.isValidPositive) {
    return null;
  }
  if (surface == null || !surface.isValidPositive) {
    return null;
  }
  // Never emit a buffer rectangle smaller than the visible frame.
  if (surface.width + 1.0 < frame.width ||
      surface.height + 1.0 < frame.height) {
    return null;
  }
  final anchor = content != null && content.isValidPositive ? content : surface;
  return LogicalRect(
    x: frame.x + (surface.x - anchor.x),
    y: frame.y + (surface.y - anchor.y),
    width: surface.width,
    height: surface.height,
  );
}

/// Returns whether [window] is located on its output's active workspace.
bool isWindowOnActiveWorkspace(
  WindowSnapshot window,
  Map<int, OutputSnapshot> outputsByMonitorId,
) {
  final output = outputsByMonitorId[window.monitorId];
  if (output == null) {
    return false;
  }
  return window.pinned || window.workspaceId == output.activeWorkspace;
}

/// Resolves the authoritative focused window ID, clearing focus when locked,
/// minimized, covered by a shell overlay, or off the active workspace.
int? resolveFocusedWindowId(
  DesktopSnapshot snapshot, {
  Map<int, CompositorWindowMeta> compositorMeta =
      const <int, CompositorWindowMeta>{},
  CompositorSessionActivity? activity,
}) {
  final blocked =
      snapshot.locked ||
      snapshot.overlayActive ||
      (activity?.locked ?? false) ||
      (activity?.shellCapturesKeyboard ?? false);
  if (blocked) {
    return null;
  }

  final outputMap = <int, OutputSnapshot>{
    for (final output in snapshot.outputs) output.monitorId: output,
  };

  final candidateId = snapshot.focusedWindowId;
  if (candidateId != null) {
    for (final window in snapshot.windows) {
      if (window.id == candidateId) {
        if (window.minimized || !isWindowOnActiveWorkspace(window, outputMap)) {
          return null;
        }
        return candidateId;
      }
    }
    return null;
  }

  // Before the first activation event arrives after a hot-reload, fall back
  // to the compositor's authoritative `windows.get` focus flag.
  if (!snapshot.focusKnown) {
    for (final window in snapshot.windows) {
      final meta = compositorMeta[window.id];
      if (meta != null &&
          meta.focused &&
          !window.minimized &&
          isWindowOnActiveWorkspace(window, outputMap)) {
        return window.id;
      }
    }
  }
  return null;
}

/// Builds the JSON-serializable window list expected by
/// `computer-use-linux`'s WindowControl `ListWindows` method.
List<Map<String, Object?>> buildWindowListPayload(
  DesktopSnapshot snapshot, {
  Map<int, CompositorWindowMeta> compositorMeta =
      const <int, CompositorWindowMeta>{},
  CompositorSessionActivity? activity,
}) {
  final scale = uniformOutputScale(snapshot.outputs);
  final outputMap = <int, OutputSnapshot>{
    for (final output in snapshot.outputs) output.monitorId: output,
  };
  final focusedId = resolveFocusedWindowId(
    snapshot,
    compositorMeta: compositorMeta,
    activity: activity,
  );

  final rows = <Map<String, Object?>>[];
  for (final window in snapshot.windows) {
    final frame = window.bounds;
    final bounds = frame != null && frame.isValidPositive && scale != null
        ? scaleRectToDesktopPixels(frame, scale)
        : null;
    final logicalBuffer = computeLogicalBufferBounds(
      frame: frame,
      content: window.contentRect,
      surface: window.surfaceRect,
    );
    final bufferBounds = logicalBuffer != null && scale != null
        ? scaleRectToDesktopPixels(logicalBuffer, scale)
        : null;

    final meta = compositorMeta[window.id];
    final clientType = switch (meta?.x11) {
      true => 'x11',
      false => 'wayland',
      null => null,
    };

    rows.add(<String, Object?>{
      'window_id': window.id,
      'title': window.title,
      'app_id': window.appId,
      'wm_class': window.appId,
      'pid': meta?.pid,
      'bounds': bounds,
      'buffer_bounds': bufferBounds,
      'workspace': window.workspaceId,
      'on_active_workspace': isWindowOnActiveWorkspace(window, outputMap),
      'focused': focusedId == window.id,
      'hidden': window.minimized,
      'client_type': clientType,
      'backend': 'denial-native',
    });
  }
  return rows;
}

/// Builds the JSON-serializable monitor layout expected by `GetMonitorLayout`.
List<Map<String, Object?>> buildMonitorLayoutPayload(
  List<OutputSnapshot> outputs,
) {
  return <Map<String, Object?>>[
    for (var i = 0; i < outputs.length; i++)
      <String, Object?>{
        'index': outputs[i].monitorId,
        'x': roundDesktopPixel(outputs[i].bounds.x * outputs[i].scale),
        'y': roundDesktopPixel(outputs[i].bounds.y * outputs[i].scale),
        'width': roundDesktopPixel(outputs[i].bounds.width * outputs[i].scale),
        'height': roundDesktopPixel(
          outputs[i].bounds.height * outputs[i].scale,
        ),
        'scale': outputs[i].scale,
        'primary': i == 0,
      },
  ];
}

/// Computes and validates the target logical frame rectangle for `MoveWindow`.
LogicalRect computeMoveTargetRect({
  required LogicalRect currentFrame,
  required int desktopX,
  required int desktopY,
  required double scale,
}) {
  final target = LogicalRect(
    x: desktopX / scale,
    y: desktopY / scale,
    width: currentFrame.width,
    height: currentFrame.height,
  );
  validateLogicalWindowRect(target);
  return target;
}

/// Computes and validates the target logical frame rectangle for
/// `ResizeWindow`.
LogicalRect computeResizeTargetRect({
  required LogicalRect currentFrame,
  required int desktopWidth,
  required int desktopHeight,
  required double scale,
}) {
  if (desktopWidth <= 0 || desktopHeight <= 0) {
    throw ArgumentError('size must be positive');
  }
  final target = LogicalRect(
    x: currentFrame.x,
    y: currentFrame.y,
    width: desktopWidth / scale,
    height: desktopHeight / scale,
  );
  validateLogicalWindowRect(target);
  return target;
}

/// Validates a target logical rectangle against Denial compositor limits.
void validateLogicalWindowRect(LogicalRect rect) {
  if (!rect.isValidPositive ||
      rect.x < 0.0 ||
      rect.y < 0.0 ||
      rect.right > kMaxLogicalSceneExtent ||
      rect.bottom > kMaxLogicalSceneExtent ||
      rect.width < kMinLogicalWindowExtent ||
      rect.height < kMinLogicalWindowExtent) {
    throw ArgumentError('Geometry outside supported range');
  }
}

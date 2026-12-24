// SPDX-License-Identifier: GPL-3.0-or-later

/// Denial Flutter SDK adapter implementing [WindowControlDelegate].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:denial_flutter_sdk/models.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'control_client.dart';
import 'dbus_service.dart';
import 'window_protocol.dart';

/// Bridges Denial's in-process Flutter shell providers and `deniald` control
/// socket to the WindowControl D-Bus interface.
final class DenialWindowController implements WindowControlDelegate {
  DenialWindowController({
    required WidgetRef ref,
    required ShellSurfaceEnvironment Function() readEnvironment,
    required bool Function() isMounted,
    required bool Function() readRestrictCallers,
    DenialControlClient? controlClient,
  }) : _ref = ref,
       _readEnvironment = readEnvironment,
       _isMounted = isMounted,
       _readRestrictCallers = readRestrictCallers,
       _controlClient = controlClient ?? DenialControlClient();

  final WidgetRef _ref;
  final ShellSurfaceEnvironment Function() _readEnvironment;
  final bool Function() _isMounted;
  final bool Function() _readRestrictCallers;
  final DenialControlClient _controlClient;

  StreamSubscription<int>? _activationSub;
  int? _focusedWindowId;
  int _activationRevision = 0;
  Future<void> _mutationQueue = Future<void>.value();

  @override
  bool get restrictCallers => _readRestrictCallers();

  /// Subscribes to compositor window activation events.
  void start() {
    final shell = _ref.read(shellControllerProvider);
    if (shell.activationRevision > 0) {
      _focusedWindowId = shell.foregroundWindow?.windowId;
    }
    final bridge = _ref.read(denialBridgeProvider);
    _activationSub = bridge.windowActivations.listen((windowId) {
      _focusedWindowId = windowId;
      _activationRevision++;
    });
  }

  /// Releases subscriptions owned by this controller.
  Future<void> dispose() async {
    await _activationSub?.cancel();
    _activationSub = null;
  }

  @override
  Future<String> listWindowsJson() async {
    _ensureMounted();
    final metaFuture = _controlClient.fetchWindowsById();
    final activityFuture = _controlClient.fetchSessionActivity();
    final snapshot = _captureSnapshot();
    final meta = await metaFuture;
    final activity = await activityFuture;
    final payload = buildWindowListPayload(
      snapshot,
      compositorMeta: meta,
      activity: activity,
    );
    return jsonEncode(payload);
  }

  @override
  Future<String> getMonitorLayoutJson() async {
    _ensureMounted();
    final snapshot = _captureSnapshot();
    return jsonEncode(buildMonitorLayoutPayload(snapshot.outputs));
  }

  @override
  Future<WindowOpResult> activateWindow(int windowId) =>
      _enqueueMutation(() => _activateWindowLocked(windowId));

  @override
  Future<WindowOpResult> moveWindow(int windowId, int x, int y) =>
      _enqueueMutation(
        () => _placeWindowLocked(
          operation: 'MoveWindow',
          windowId: windowId,
          buildTarget: (frame, scale) => computeMoveTargetRect(
            currentFrame: frame,
            desktopX: x,
            desktopY: y,
            scale: scale,
          ),
        ),
      );

  @override
  Future<WindowOpResult> resizeWindow(int windowId, int width, int height) =>
      _enqueueMutation(
        () => _placeWindowLocked(
          operation: 'ResizeWindow',
          windowId: windowId,
          buildTarget: (frame, scale) => computeResizeTargetRect(
            currentFrame: frame,
            desktopWidth: width,
            desktopHeight: height,
            scale: scale,
          ),
        ),
      );

  Future<WindowOpResult> _enqueueMutation(
    Future<WindowOpResult> Function() action,
  ) {
    final completer = Completer<WindowOpResult>();
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (error) {
        completer.complete(
          WindowOpResult(ok: false, message: error.toString()),
        );
      }
    });
    return completer.future;
  }

  Future<WindowOpResult> _activateWindowLocked(int windowId) async {
    _ensureMounted();
    await _ensureInputAllowed();
    final window = _findUserWindow(windowId);
    if (window == null) {
      return WindowOpResult(
        ok: false,
        message:
            'unknown/closed native window id $windowId; refresh window list',
      );
    }

    final outputs =
        _ref.read(displayLayoutProvider)?.outputs ?? const <DisplayOutput>[];
    final output = outputs
        .where((candidate) => candidate.monitorId == window.monitorId)
        .firstOrNull;
    if (output == null) {
      return const WindowOpResult(
        ok: false,
        message: 'window output is unavailable',
      );
    }

    final bridge = _ref.read(denialBridgeProvider);
    final alreadyOnActiveWorkspace =
        window.pinned || output.activeWorkspace == window.workspaceId;
    final alreadyFocused =
        alreadyOnActiveWorkspace &&
        !window.minimized &&
        _focusedWindowId == windowId;

    if (!alreadyOnActiveWorkspace) {
      bridge.switchWorkspace(
        monitorId: window.monitorId,
        workspaceId: window.workspaceId,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    final beforeRevision = _activationRevision;
    bridge.focusWindow(window);

    final maxPolls = alreadyFocused ? 6 : 40;
    for (var i = 0; i < maxPolls; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (!_isMounted()) {
        return const WindowOpResult(ok: false, message: 'bridge disposed');
      }
      if (_activationRevision > beforeRevision &&
          _focusedWindowId == windowId) {
        return WindowOpResult(
          ok: true,
          message: 'Activated window_id $windowId (confirmed by Denial)',
        );
      }
    }

    if (alreadyFocused && _focusedWindowId == windowId) {
      return WindowOpResult(
        ok: true,
        message: 'Window $windowId is already focused on active workspace',
      );
    }

    return WindowOpResult(
      ok: false,
      message: 'native focus was not acknowledged for window_id $windowId',
    );
  }

  Future<WindowOpResult> _placeWindowLocked({
    required String operation,
    required int windowId,
    required LogicalRect Function(LogicalRect currentFrame, double scale)
    buildTarget,
  }) async {
    _ensureMounted();
    await _ensureInputAllowed();
    final snapshot = _captureSnapshot();
    final scale = uniformOutputScale(snapshot.outputs);
    if (scale == null) {
      return const WindowOpResult(
        ok: false,
        message: 'mixed-scale or empty output layout; window geometry refused',
      );
    }

    final window = _findUserWindow(windowId);
    if (window == null) {
      return WindowOpResult(
        ok: false,
        message:
            'unknown/closed native window id $windowId; refresh window list',
      );
    }
    final currentGeometry = window.geometry;
    if (currentGeometry == null) {
      return const WindowOpResult(
        ok: false,
        message: 'window geometry unavailable',
      );
    }

    final currentFrame = _toLogicalRect(currentGeometry);
    final LogicalRect target;
    try {
      target = buildTarget(currentFrame, scale);
    } on ArgumentError catch (error) {
      return WindowOpResult(
        ok: false,
        message: error.message?.toString() ?? error.toString(),
      );
    }

    final bridge = _ref.read(denialBridgeProvider);
    final rect = Rect.fromLTWH(target.x, target.y, target.width, target.height);
    final result = await bridge
        .placeWindow(window, DenialWindowPlace.free(rect))
        .timeout(const Duration(seconds: 3));

    if (!result.refused) {
      return WindowOpResult(
        ok: true,
        message:
            '$operation confirmed by Denial (${result.status.name}) for '
            'window_id $windowId',
      );
    }

    // In scrolling/tiling layouts, Denial may refuse free placement via
    // placeWindow; fall back to exact configureWindow and verify readback.
    bridge.configureWindow(window, rect, exact: true);
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (!_isMounted()) {
        return const WindowOpResult(ok: false, message: 'bridge disposed');
      }
      final updated = _findUserWindow(windowId)?.geometry;
      if (updated != null &&
          (updated.left - rect.left).abs() <= 2.0 &&
          (updated.top - rect.top).abs() <= 2.0 &&
          (updated.width - rect.width).abs() <= 2.0 &&
          (updated.height - rect.height).abs() <= 2.0) {
        return WindowOpResult(
          ok: true,
          message:
              '$operation confirmed by Denial exact configure for '
              'window_id $windowId',
        );
      }
    }

    return WindowOpResult(
      ok: false,
      message: '$operation was not applied by Denial for window_id $windowId',
    );
  }

  Future<void> _ensureInputAllowed() async {
    final snapshot = _captureSnapshot();
    if (snapshot.locked || snapshot.overlayActive) {
      throw StateError('session locked or shell overlay active');
    }
    final activity = await _controlClient.fetchSessionActivity();
    if (activity != null) {
      if (activity.locked) {
        throw StateError('session locked; window operation refused');
      }
      if (activity.shellCapturesKeyboard) {
        throw StateError(
          'shell overlay owns keyboard; close it before targeting a window',
        );
      }
    }
  }

  void _ensureMounted() {
    if (!_isMounted()) {
      throw StateError('Computer Use Linux bridge is disposed');
    }
  }

  DenialWindow? _findUserWindow(int windowId) {
    final windows = _ref.read(shellControllerProvider).openAppWindows;
    for (final window in windows) {
      if (window.windowId == windowId && window.isUserApp) {
        return window;
      }
    }
    return null;
  }

  DesktopSnapshot _captureSnapshot() {
    final shell = _ref.read(shellControllerProvider);
    final layout = _ref.read(displayLayoutProvider);
    final env = _readEnvironment();
    final blocked =
        shell.locked ||
        env.overview ||
        env.desktopVisible ||
        env.wallpaperSelectorVisible;

    final windows = <WindowSnapshot>[
      for (final w in shell.openAppWindows)
        if (w.isUserApp)
          WindowSnapshot(
            id: w.windowId,
            title: w.title,
            appId: w.appId,
            monitorId: w.monitorId,
            workspaceId: w.workspaceId,
            minimized: w.minimized,
            maximized: w.maximized,
            fullscreen: w.fullscreen,
            pinned: w.pinned,
            bounds: w.geometry == null ? null : _toLogicalRect(w.geometry!),
            contentRect: _toLogicalRect(w.contentCoordinateRect),
            surfaceRect: _toLogicalRect(w.presentationCoordinateRect),
          ),
    ];

    final outputs = <OutputSnapshot>[
      for (final o in layout?.outputs ?? const <DisplayOutput>[])
        OutputSnapshot(
          monitorId: o.monitorId,
          name: o.name,
          scale: o.scale,
          activeWorkspace: o.activeWorkspace,
          bounds: _toLogicalRect(o.logicalRect),
        ),
    ];

    return DesktopSnapshot(
      locked: shell.locked,
      overlayActive: blocked,
      focusKnown: _focusedWindowId != null,
      focusedWindowId: _focusedWindowId,
      windows: windows,
      outputs: outputs,
    );
  }

  static LogicalRect _toLogicalRect(Rect rect) => LogicalRect(
    x: rect.left,
    y: rect.top,
    width: rect.width,
    height: rect.height,
  );
}

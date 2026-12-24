@Plugin()
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:denial_sdk/composition.dart';
import 'package:denial_flutter_sdk/platform.dart';
import 'package:denial_flutter_sdk/state.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'text_policy.dart';

@Provides(ShellSurface)
final class ComputerUseBridge implements ShellSurface {
  const ComputerUseBridge();
  @override
  String get id => 'denial_computer_use_bridge.endpoint';
  @override
  ShellSurfaceLayer get layer => ShellSurfaceLayer.desktop;
  @override
  ShellSurfacePlacement? place(ShellSurfaceEnvironment environment) =>
      !environment.isMainOutput
      ? null
      : ShellSurfacePlacement(
          bounds: Rect.fromLTWH(
            environment.workArea.left,
            environment.workArea.top,
            1,
            1,
          ),
          visible: true,
        );
  @override
  Widget build(BuildContext context, {required ShellSurfaceContext surface}) =>
      _Endpoint(surface: surface);
}

class _Endpoint extends ConsumerStatefulWidget {
  const _Endpoint({required this.surface});
  final ShellSurfaceContext surface;
  @override
  ConsumerState<_Endpoint> createState() => _EndpointState();
}

class _EndpointState extends ConsumerState<_Endpoint> {
  ServerSocket? _server;
  String? _path;
  StreamSubscription<int>? _activation;
  StreamSubscription<DenialTextInputState>? _textInputSubscription;
  DenialTextInputState? _textInput;
  final _usedTextRequests = <String>{};
  int? _focused;
  int _revision = 0;
  final _clients = <Socket>{};
  Future<void> _mutations = Future.value();

  @override
  void initState() {
    super.initState();
    final bridge = ref.read(denialBridgeProvider);
    final shell = ref.read(shellControllerProvider);
    if (shell.activationRevision > 0)
      _focused = shell.foregroundWindow?.windowId;
    _activation = bridge.windowActivations.listen((id) {
      _focused = id;
      _revision++;
    });
    _textInputSubscription = bridge.textInputStates.listen((state) {
      _textInput = state;
    });
    unawaited(_start());
  }

  Future<void> _start() async {
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    if (runtime == null) return;
    final dir = Directory('$runtime/denial-bridge');
    await dir.create(recursive: true);
    await Process.run('/usr/bin/chmod', ['700', dir.path]);
    final token = '$pid-${DateTime.now().microsecondsSinceEpoch}';
    final path = '${dir.path}/native.$token.sock';
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.unixDomainSock) {
          throw StateError('Native bridge path is not a socket');
        }
        Socket? probe;
        try {
          probe = await Socket.connect(
            InternetAddress(path, type: InternetAddressType.unix),
            0,
            timeout: const Duration(milliseconds: 200),
          );
        } on SocketException {
          await File(path).delete();
        } finally {
          probe?.destroy();
        }
        if (probe != null) throw StateError('Native bridge already running');
      }
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      if (!mounted) {
        await server.close();
        await File(path).delete();
        return;
      }
      _server = server;
      _path = path;
      await Process.run('/usr/bin/chmod', ['600', path]);
      server.listen(_client);
      final pointer = File('${dir.path}/native-endpoint.json');
      final pending = File('${dir.path}/.endpoint-$token.tmp');
      await pending.writeAsString(
        jsonEncode({'version': 1, 'path': path, 'pid': pid}),
      );
      await Process.run('/usr/bin/chmod', ['600', pending.path]);
      await pending.rename(pointer.path);
    } on Object catch (e) {
      debugPrint('Computer Use native endpoint unavailable: $e');
      await File('${dir.path}/native-error.txt').writeAsString(e.toString());
    }
  }

  Map<String, Object?> _state() {
    final shell = ref.read(shellControllerProvider);
    final layout = ref.read(displayLayoutProvider);
    final env = widget.surface.environment;
    final windows = shell.openAppWindows;
    // Use only compositor activation events, never our requested target.
    final focus = windows.any((w) => w.windowId == _focused && !w.minimized)
        ? _focused
        : null;
    final blocked =
        shell.locked ||
        env.overview ||
        env.desktopVisible ||
        env.wallpaperSelectorVisible;
    return {
      'version': 1,
      'backend': 'denial-native-plugin',
      'pid': pid,
      'focus_known': _focused != null,
      'focused_window_id': blocked ? null : focus,
      'activation_revision': _revision,
      'text_input': _textInput == null
          ? null
          : {
              'active': _textInput!.active,
              'legacy': _textInput!.legacy,
              'activation_serial': _textInput!.activationSerial,
              'content_hint': _textInput!.contentHint,
              'content_purpose': _textInput!.contentPurpose,
            },
      'locked': shell.locked,
      'overlay': blocked,
      'windows': [
        for (final w in windows)
          {
            'id': w.windowId,
            'object_id': w.objectId,
            'title': w.title,
            'app_id': w.appId,
            'monitor_id': w.monitorId,
            'workspace_id': w.workspaceId,
            'minimized': w.minimized,
            'maximized': w.maximized,
            'fullscreen': w.fullscreen,
            'pinned': w.pinned,
            'bounds': w.geometry == null
                ? null
                : {
                    'x': w.geometry!.left,
                    'y': w.geometry!.top,
                    'width': w.geometry!.width,
                    'height': w.geometry!.height,
                  },
          },
      ],
      'outputs': [
        for (final o in layout?.outputs ?? <DisplayOutput>[])
          {
            'monitor_id': o.monitorId,
            'name': o.name,
            'scale': o.scale,
            'active_workspace': o.activeWorkspace,
            'x': o.logicalRect.left,
            'y': o.logicalRect.top,
            'width': o.logicalRect.width,
            'height': o.logicalRect.height,
          },
      ],
    };
  }

  void _client(Socket socket) {
    if (_clients.length >= 8) {
      socket.destroy();
      return;
    }
    _clients.add(socket);
    final bytes = <int>[];
    var handled = false;
    final timer = Timer(const Duration(seconds: 5), socket.destroy);
    socket.listen(
      (data) async {
        if (handled) return;
        bytes.addAll(data);
        if (bytes.length > 512 * 1024) {
          socket.destroy();
          return;
        }
        final end = bytes.indexOf(10);
        if (end < 0) return;
        handled = true;
        try {
          final req = jsonDecode(
            utf8.decode(bytes.sublist(0, end)),
          ) as Map<String, dynamic>;
          Object? result;
          if (req['method'] == 'state') {
            result = _state();
          } else {
            final done = Completer<Object?>();
            _mutations = _mutations.then((_) async {
              try {
                done.complete(await _command(req));
              } on Object catch (e, st) {
                done.completeError(e, st);
              }
            });
            result = await done.future;
          }
          socket.writeln(jsonEncode({'ok': true, 'result': result}));
        } on Object catch (e) {
          socket.writeln(jsonEncode({'ok': false, 'error': e.toString()}));
        } finally {
          timer.cancel();
          await socket.close();
          _clients.remove(socket);
        }
      },
      onDone: () {
        timer.cancel();
        _clients.remove(socket);
      },
      onError: (Object e) {
        timer.cancel();
        _clients.remove(socket);
        socket.destroy();
      },
    );
  }

  Future<Map<String, Object?>> _command(Map<String, dynamic> req) async {
    if (!mounted) throw StateError('Bridge disposed');
    if (ref.read(shellControllerProvider).locked)
      throw StateError('Session locked');
    final id = req['id'];
    final window = ref
        .read(shellControllerProvider)
        .openAppWindows
        .where((w) => w.windowId == id)
        .firstOrNull;
    if (window == null || !window.isUserApp)
      throw StateError('Unknown application window');
    final bridge = ref.read(denialBridgeProvider);
    if (req['method'] == 'type_text') {
      final before = _state();
      final request = validateNativeTextRequest(req, before);
      if (_usedTextRequests.contains(request.requestId)) {
        throw StateError(
          'Text request identity already used; input not replayed',
        );
      }
      // Mark before dispatch. A lost reply or failed observation is never a
      // reason to send the same input twice. Keep this bounded and session-local.
      if (_usedTextRequests.length >= 256) {
        _usedTextRequests.remove(_usedTextRequests.first);
      }
      _usedTextRequests.add(request.requestId);
      bridge.sendKeyboardText(request.text);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final after = _state();
      if (after['focused_window_id'] != request.windowId ||
          after['activation_revision'] != before['activation_revision'] ||
          after['locked'] != false ||
          after['overlay'] != false) {
        throw StateError(
          'Focus changed after dispatch; outcome unverified, do not replay',
        );
      }
      return {
        ...after,
        'text_delivery': {
          'backend': 'denial-native-text-input',
          'request_id': request.requestId,
          'window_id': request.windowId,
          'dispatched': true,
          'verified': false,
        },
      };
    }
    if (req['method'] == 'focus') {
      final outputs =
          ref.read(displayLayoutProvider)?.outputs ?? <DisplayOutput>[];
      final output = outputs
          .where((o) => o.monitorId == window.monitorId)
          .firstOrNull;
      if (output == null) throw StateError('Window output is unavailable');
      if (output.activeWorkspace != window.workspaceId && !window.pinned) {
        bridge.switchWorkspace(
          monitorId: window.monitorId,
          workspaceId: window.workspaceId,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final revision = _revision;
      bridge.focusWindow(window);
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        if (_revision > revision && _focused == id) return _state();
      }
      throw StateError('Native focus was not acknowledged');
    }
    if (req['method'] == 'configure') {
      final current = window.geometry;
      if (current == null) throw StateError('Window geometry unavailable');
      double value(String key, double fallback) {
        final v = req[key];
        if (v == null) return fallback;
        if (v is! num || !v.isFinite) throw ArgumentError('Invalid $key');
        return v.toDouble();
      }

      final rect = Rect.fromLTWH(
        value('x', current.left),
        value('y', current.top),
        value('width', current.width),
        value('height', current.height),
      );
      if (rect.left < 0 ||
          rect.top < 0 ||
          rect.right > 16384 ||
          rect.bottom > 16384 ||
          rect.width < 64 ||
          rect.height < 64)
        throw ArgumentError('Geometry outside supported range');
      bridge.configureWindow(window, rect, exact: true);
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final updated = ref
            .read(shellControllerProvider)
            .openAppWindows
            .where((w) => w.windowId == id)
            .firstOrNull;
        final g = updated?.geometry;
        if (g != null &&
            (g.left - rect.left).abs() <= 1 &&
            (g.top - rect.top).abs() <= 1 &&
            (g.width - rect.width).abs() <= 1 &&
            (g.height - rect.height).abs() <= 1)
          return _state();
      }
      throw StateError('Compositor did not apply requested geometry');
    }
    throw ArgumentError('Unsupported native bridge method');
  }

  @override
  void dispose() {
    unawaited(_activation?.cancel());
    unawaited(_textInputSubscription?.cancel());
    for (final c in _clients) {
      c.destroy();
    }
    unawaited(_server?.close());
    final path = _path;
    if (path != null)
      unawaited(File(path).delete().catchError((Object _) => File(path)));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const IgnorePointer(child: SizedBox.shrink());
}

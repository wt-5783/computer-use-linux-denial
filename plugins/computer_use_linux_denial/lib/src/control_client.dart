// SPDX-License-Identifier: GPL-3.0-or-later

/// Bounded asynchronous client for Denial's compositor control socket.
///
/// Reads authoritative compositor-side metadata that is not carried on the
/// Flutter window snapshot (real client PID, X11 vs Wayland client type, and
/// session keyboard capture / lock state).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Authoritative per-window metadata returned by `deniald` `windows.get`.
final class CompositorWindowMeta {
  const CompositorWindowMeta({
    required this.id,
    this.pid,
    this.x11,
    this.focused = false,
  });

  final int id;
  final int? pid;
  final bool? x11;
  final bool focused;
}

/// Authoritative session activity state returned by `deniald` `ui.get`.
final class CompositorSessionActivity {
  const CompositorSessionActivity({
    required this.locked,
    required this.shellCapturesKeyboard,
  });

  final bool locked;
  final bool shellCapturesKeyboard;
}

/// Resolves the default Denial control socket path from environment variables.
String? resolveControlSocketPath([Map<String, String>? environment]) {
  final env = environment ?? Platform.environment;
  final explicit = env['DENIAL_SOCKET'];
  if (explicit != null && explicit.isNotEmpty) {
    return explicit;
  }
  final runtimeDir = env['XDG_RUNTIME_DIR'];
  if (runtimeDir != null && runtimeDir.isNotEmpty) {
    return '$runtimeDir/denial/control.sock';
  }
  return null;
}

/// Async, size-bounded newline-JSON client for `$DENIAL_SOCKET`.
final class DenialControlClient {
  DenialControlClient({
    String? socketPath,
    this.timeout = const Duration(seconds: 2),
    this.maxReplyBytes = 4 * 1024 * 1024,
  }) : _socketPath = socketPath;

  final String? _socketPath;
  final Duration timeout;
  final int maxReplyBytes;

  String? get socketPath => _socketPath ?? resolveControlSocketPath();

  /// Invokes one control protocol v1 method and returns its `result` object.
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?>? params,
  ]) async {
    final path = socketPath;
    if (path == null || path.isEmpty) {
      throw const SocketException('Denial control socket path is unavailable');
    }
    final socket = await Socket.connect(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
      timeout: timeout,
    );
    try {
      final payload = jsonEncode(<String, Object?>{
        'id': 1,
        'version': 1,
        'method': method,
        'params': params,
      });
      socket.add(utf8.encode('$payload\n'));
      await socket.flush().timeout(timeout);

      final line = await _readLineBounded(socket).timeout(timeout);
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, Object?>) {
        throw const FormatException(
          'Denial control reply is not a JSON object',
        );
      }
      if (decoded['ok'] != true) {
        throw StateError('$method: ${decoded['error'] ?? decoded}');
      }
      final result = decoded['result'];
      if (result is Map<String, Object?>) {
        return result;
      }
      return const <String, Object?>{};
    } finally {
      socket.destroy();
    }
  }

  /// Fetches compositor window metadata keyed by native window ID.
  ///
  /// Returns an empty map if the control socket is temporarily unreachable so
  /// window listing degrades gracefully rather than failing outright.
  Future<Map<int, CompositorWindowMeta>> fetchWindowsById() async {
    try {
      final result = await call('windows.get');
      return parseCompositorWindows(result);
    } on Object {
      return const <int, CompositorWindowMeta>{};
    }
  }

  /// Fetches session lock / shell keyboard capture state.
  ///
  /// Returns `null` if the control socket cannot be queried.
  Future<CompositorSessionActivity?> fetchSessionActivity() async {
    try {
      final result = await call('ui.get');
      return parseSessionActivity(result);
    } on Object {
      return null;
    }
  }

  Future<String> _readLineBounded(Socket socket) async {
    final buffer = <int>[];
    final completer = Completer<String>();
    late final StreamSubscription<List<int>> sub;
    sub = socket.listen(
      (chunk) {
        if (completer.isCompleted) {
          return;
        }
        final newlineIndex = chunk.indexOf(10);
        if (newlineIndex >= 0) {
          if (buffer.length + newlineIndex > maxReplyBytes) {
            completer.completeError(
              const FormatException('Denial control reply exceeds size limit'),
            );
            unawaited(sub.cancel());
            return;
          }
          buffer.addAll(chunk.sublist(0, newlineIndex));
          completer.complete(utf8.decode(buffer));
          unawaited(sub.cancel());
          return;
        }
        if (buffer.length + chunk.length > maxReplyBytes) {
          completer.completeError(
            const FormatException('Denial control reply exceeds size limit'),
          );
          unawaited(sub.cancel());
          return;
        }
        buffer.addAll(chunk);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            const SocketException('Denial closed without a complete response'),
          );
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }
}

/// Parses `windows.get` result payload into a map keyed by native window ID.
Map<int, CompositorWindowMeta> parseCompositorWindows(
  Map<String, Object?> result,
) {
  final rawWindows = result['windows'];
  if (rawWindows is! List<Object?>) {
    return const <int, CompositorWindowMeta>{};
  }
  final byId = <int, CompositorWindowMeta>{};
  for (final item in rawWindows) {
    if (item is! Map<Object?, Object?>) {
      continue;
    }
    final wid = _parseWindowId(item['id']);
    if (wid == null) {
      continue;
    }
    final rawPid = item['pid'];
    final pid = rawPid is int && rawPid > 0 ? rawPid : null;
    final rawX11 = item['x11'];
    final x11 = rawX11 is bool ? rawX11 : null;
    final focused = item['focused'] == true;
    byId[wid] = CompositorWindowMeta(
      id: wid,
      pid: pid,
      x11: x11,
      focused: focused,
    );
  }
  return byId;
}

/// Parses `ui.get` result payload into a [CompositorSessionActivity].
CompositorSessionActivity? parseSessionActivity(Map<String, Object?> result) {
  final raw = result['session_activity'];
  if (raw is! Map<Object?, Object?>) {
    return null;
  }
  final locked = raw['locked'];
  if (locked is! bool) {
    return null;
  }
  return CompositorSessionActivity(
    locked: locked,
    shellCapturesKeyboard: raw['shell_captures_keyboard'] == true,
  );
}

int? _parseWindowId(Object? raw) {
  if (raw is int) {
    return raw;
  }
  if (raw is String) {
    return int.tryParse(raw);
  }
  return null;
}

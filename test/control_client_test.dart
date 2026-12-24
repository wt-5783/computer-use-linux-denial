// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:computer_use_linux_denial/src/control_client.dart';

void _expect(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('$label: expected <$expected>, got <$actual>');
  }
}

Future<void> main() async {
  // Socket path resolution order.
  _expect(
    resolveControlSocketPath(<String, String>{
      'DENIAL_SOCKET': '/tmp/custom.sock',
      'XDG_RUNTIME_DIR': '/run/user/1000',
    }),
    '/tmp/custom.sock',
    'explicit DENIAL_SOCKET wins',
  );
  _expect(
    resolveControlSocketPath(<String, String>{
      'XDG_RUNTIME_DIR': '/run/user/1000',
    }),
    '/run/user/1000/denial/control.sock',
    'falls back to XDG_RUNTIME_DIR',
  );
  _expect(resolveControlSocketPath(<String, String>{}), null, 'empty env');

  // Parse compositor windows metadata (string and int IDs, bad PIDs ignored).
  final parsed = parseCompositorWindows(<String, Object?>{
    'windows': <Object?>[
      <String, Object?>{
        'id': '45',
        'pid': 16220,
        'x11': false,
        'focused': true,
      },
      <String, Object?>{'id': 271, 'pid': 26638, 'x11': true, 'focused': false},
      <String, Object?>{'id': '99', 'pid': 0, 'x11': 'bad'},
      <String, Object?>{'id': 'not-an-int', 'pid': 123},
    ],
  });
  _expect(parsed.length, 3, 'valid window count');
  _expect(parsed[45]?.pid, 16220, 'string ID parsed with PID');
  _expect(parsed[45]?.x11, false, 'wayland client_type');
  _expect(parsed[45]?.focused, true, 'focused flag');
  _expect(parsed[271]?.x11, true, 'x11 client_type');
  _expect(parsed[99]?.pid, null, 'non-positive PID dropped');
  _expect(parsed[99]?.x11, null, 'non-bool x11 dropped');

  // Parse session activity.
  final activity = parseSessionActivity(<String, Object?>{
    'session_activity': <String, Object?>{
      'locked': false,
      'shell_captures_keyboard': true,
    },
  });
  _expect(activity?.locked, false, 'activity locked');
  _expect(
    activity?.shellCapturesKeyboard,
    true,
    'activity shell_captures_keyboard',
  );
  _expect(parseSessionActivity(<String, Object?>{}), null, 'missing activity');

  // Live Unix socket round-trip test.
  final tmpDir = await Directory.systemTemp.createTemp('cul_denial_ctrl_');
  final sockPath = '${tmpDir.path}/control.sock';
  final server = await ServerSocket.bind(
    InternetAddress(sockPath, type: InternetAddressType.unix),
    0,
  );
  try {
    server.listen((client) {
      final bytes = <int>[];
      client.listen((chunk) {
        bytes.addAll(chunk);
        final nl = bytes.indexOf(10);
        if (nl < 0) {
          return;
        }
        final req = jsonDecode(
          utf8.decode(bytes.sublist(0, nl)),
        ) as Map<String, Object?>;
        final method = req['method'];
        if (method == 'windows.get') {
          client.writeln(
            jsonEncode(<String, Object?>{
              'id': 1,
              'ok': true,
              'result': <String, Object?>{
                'windows': <Object?>[
                  <String, Object?>{
                    'id': '80',
                    'pid': 6248,
                    'x11': false,
                    'focused': true,
                  },
                ],
              },
            }),
          );
        } else if (method == 'ui.get') {
          client.writeln(
            jsonEncode(<String, Object?>{
              'id': 1,
              'ok': true,
              'result': <String, Object?>{
                'session_activity': <String, Object?>{
                  'locked': true,
                  'shell_captures_keyboard': false,
                },
              },
            }),
          );
        } else {
          client.writeln(
            jsonEncode(<String, Object?>{
              'id': 1,
              'ok': false,
              'error': 'nope',
            }),
          );
        }
        client.destroy();
      });
    });

    final client = DenialControlClient(socketPath: sockPath);
    final windows = await client.fetchWindowsById();
    _expect(windows[80]?.pid, 6248, 'live socket windows.get');

    final ui = await client.fetchSessionActivity();
    _expect(ui?.locked, true, 'live socket ui.get');

    // Missing socket degrades gracefully.
    final missing = DenialControlClient(
      socketPath: '${tmpDir.path}/absent.sock',
    );
    _expect((await missing.fetchWindowsById()).isEmpty, true, 'missing sock');
    _expect(await missing.fetchSessionActivity(), null, 'missing sock ui');
  } finally {
    await server.close();
    await tmpDir.delete(recursive: true);
  }

  print('control_client_test: 17 checks passed');
}

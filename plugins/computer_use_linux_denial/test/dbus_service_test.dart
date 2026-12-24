// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';

import 'package:computer_use_linux_denial/src/dbus_service.dart';
import 'package:dbus/dbus.dart';

void _expect(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('$label: expected <$expected>, got <$actual>');
  }
}

final class _FakeDelegate implements WindowControlDelegate {
  @override
  bool restrictCallers = true;

  int? lastActivated;
  (int, int, int)? lastMoved;
  (int, int, int)? lastResized;

  @override
  Future<String> listWindowsJson() async => '[{"window_id":80}]';

  @override
  Future<String> getMonitorLayoutJson() async => '[{"index":36}]';

  @override
  Future<WindowOpResult> activateWindow(int windowId) async {
    lastActivated = windowId;
    return WindowOpResult(ok: true, message: 'activated $windowId');
  }

  @override
  Future<WindowOpResult> moveWindow(int windowId, int x, int y) async {
    lastMoved = (windowId, x, y);
    return const WindowOpResult(ok: true, message: 'moved');
  }

  @override
  Future<WindowOpResult> resizeWindow(
    int windowId,
    int width,
    int height,
  ) async {
    lastResized = (windowId, width, height);
    return const WindowOpResult(ok: true, message: 'resized');
  }
}

Future<void> main() async {
  final delegate = _FakeDelegate();
  var allowCaller = true;
  final obj = WindowControlDBusObject(
    delegate: delegate,
    verifyCaller: (sender) async => allowCaller ? null : 'denied $sender',
  );

  // Introspection includes all 8 protocol methods.
  final ifaces = obj.introspect();
  _expect(ifaces.length, 1, 'one interface');
  _expect(ifaces.first.name, kWindowControlService, 'interface name');
  _expect(ifaces.first.methods.length, 8, 'eight methods');

  // Denied caller receives org.freedesktop.DBus.Error.AccessDenied.
  allowCaller = false;
  final denied = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.99',
      interface: kWindowControlService,
      name: 'ListWindows',
    ),
  );
  _expect(denied is DBusMethodErrorResponse, true, 'denied is error');
  _expect(
    (denied as DBusMethodErrorResponse).errorName,
    'org.freedesktop.DBus.Error.AccessDenied',
    'access denied error name',
  );

  // Allowed caller succeeds on ListWindows and GetMonitorLayout.
  allowCaller = true;
  final listResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'ListWindows',
    ),
  );
  _expect(listResp.returnValues.first.asString(), '[{"window_id":80}]', 'list');

  final monResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'GetMonitorLayout',
    ),
  );
  _expect(monResp.returnValues.first.asString(), '[{"index":36}]', 'monitors');

  // ActivateWindow, MoveWindow, ResizeWindow argument validation and dispatch.
  final actResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'ActivateWindow',
      values: <DBusValue>[DBusUint64(80)],
    ),
  );
  _expect(actResp.returnValues[0].asBoolean(), true, 'activate ok');
  _expect(delegate.lastActivated, 80, 'activate id');

  final moveResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'MoveWindow',
      values: <DBusValue>[DBusUint64(80), DBusInt32(200), DBusInt32(100)],
    ),
  );
  _expect(moveResp.returnValues[0].asBoolean(), true, 'move ok');
  _expect(delegate.lastMoved, (80, 200, 100), 'move args');

  final resizeResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'ResizeWindow',
      values: <DBusValue>[DBusUint64(80), DBusInt32(1200), DBusInt32(800)],
    ),
  );
  _expect(resizeResp.returnValues[0].asBoolean(), true, 'resize ok');
  _expect(delegate.lastResized, (80, 1200, 800), 'resize args');

  // Invalid argument types return InvalidArgs.
  final badArgs = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'ActivateWindow',
      values: <DBusValue>[DBusInt32(80)],
    ),
  );
  _expect(
    (badArgs as DBusMethodErrorResponse).errorName,
    'org.freedesktop.DBus.Error.InvalidArgs',
    'wrong arg signature rejected',
  );

  // Indicator stubs match expected D-Bus signatures.
  final showResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'ShowIndicator',
      values: <DBusValue>[DBusString('{}'), DBusUint32(0)],
    ),
  );
  _expect(showResp.returnValues.isEmpty, true, 'ShowIndicator void reply');

  final hideResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'HideIndicator',
    ),
  );
  _expect(
    hideResp.returnValues.first.asBoolean(),
    false,
    'HideIndicator false',
  );

  final stateResp = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'GetIndicatorState',
    ),
  );
  final stateJson = jsonDecode(
    stateResp.returnValues.first.asString(),
  ) as Map<String, Object?>;
  _expect(stateJson['backend'], 'denial', 'indicator backend');
  _expect(stateJson['supported'], false, 'indicator supported');

  // Unknown interface and unknown method errors.
  final badIface = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: 'org.example.Other',
      name: 'ListWindows',
    ),
  );
  _expect(
    (badIface as DBusMethodErrorResponse).errorName,
    'org.freedesktop.DBus.Error.UnknownInterface',
    'unknown interface rejected',
  );

  final badMethod = await obj.handleMethodCall(
    const DBusMethodCall(
      sender: ':1.42',
      interface: kWindowControlService,
      name: 'NoSuchMethod',
    ),
  );
  _expect(
    (badMethod as DBusMethodErrorResponse).errorName,
    'org.freedesktop.DBus.Error.UnknownMethod',
    'unknown method rejected',
  );

  print('dbus_service_test: 18 checks passed');
}

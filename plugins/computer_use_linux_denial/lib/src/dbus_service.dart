// SPDX-License-Identifier: GPL-3.0-or-later

/// D-Bus server exporting the `computer-use-linux` WindowControl protocol.
///
/// Owns both `org.gnome.Shell` and
/// `dev.avifenesh.ComputerUseLinux.WindowControl` on the same session D-Bus
/// connection using `DO_NOT_QUEUE`, so it never replaces a real GNOME Shell
/// or another running bridge instance.
library;

import 'dart:async';
import 'dart:convert';

import 'package:dbus/dbus.dart';

import 'caller_policy.dart';

/// Well-known D-Bus interface and service name expected by computer-use-linux.
const String kWindowControlService =
    'dev.avifenesh.ComputerUseLinux.WindowControl';

/// D-Bus object path expected by computer-use-linux.
const String kWindowControlObjectPath =
    '/dev/avifenesh/ComputerUseLinux/WindowControl';

/// Companion name verified on the same bus connection by computer-use-linux.
const String kGnomeShellBusName = 'org.gnome.Shell';

/// Result returned by window mutation operations (`ActivateWindow`,
/// `MoveWindow`, `ResizeWindow`).
final class WindowOpResult {
  const WindowOpResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// Backend operations invoked by [WindowControlDBusObject].
abstract interface class WindowControlDelegate {
  bool get restrictCallers;
  Future<String> listWindowsJson();
  Future<String> getMonitorLayoutJson();
  Future<WindowOpResult> activateWindow(int windowId);
  Future<WindowOpResult> moveWindow(int windowId, int x, int y);
  Future<WindowOpResult> resizeWindow(int windowId, int width, int height);
}

/// Async verifier checking whether D-Bus [sender] is allowed to call the
/// interface. Returns `null` when allowed, or a refusal message.
typedef CallerVerifier = Future<String?> Function(String? sender);

/// Exported D-Bus object implementing `dev.avifenesh.ComputerUseLinux.WindowControl`.
final class WindowControlDBusObject extends DBusObject {
  WindowControlDBusObject({
    required WindowControlDelegate delegate,
    CallerVerifier? verifyCaller,
    this.maxConcurrentRequests = 8,
  }) : _delegate = delegate,
       _verifyCaller = verifyCaller,
       super(DBusObjectPath(kWindowControlObjectPath));

  final WindowControlDelegate _delegate;
  final CallerVerifier? _verifyCaller;
  final int maxConcurrentRequests;

  int _inFlight = 0;

  @override
  List<DBusIntrospectInterface> introspect() => <DBusIntrospectInterface>[
    DBusIntrospectInterface(
      kWindowControlService,
      methods: <DBusIntrospectMethod>[
        DBusIntrospectMethod(
          'ListWindows',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'json',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'ActivateWindow',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('t'),
              DBusArgumentDirection.in_,
              name: 'window_id',
            ),
            DBusIntrospectArgument(
              DBusSignature('b'),
              DBusArgumentDirection.out,
              name: 'ok',
            ),
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'message',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'MoveWindow',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('t'),
              DBusArgumentDirection.in_,
              name: 'window_id',
            ),
            DBusIntrospectArgument(
              DBusSignature('i'),
              DBusArgumentDirection.in_,
              name: 'x',
            ),
            DBusIntrospectArgument(
              DBusSignature('i'),
              DBusArgumentDirection.in_,
              name: 'y',
            ),
            DBusIntrospectArgument(
              DBusSignature('b'),
              DBusArgumentDirection.out,
              name: 'ok',
            ),
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'message',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'ResizeWindow',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('t'),
              DBusArgumentDirection.in_,
              name: 'window_id',
            ),
            DBusIntrospectArgument(
              DBusSignature('i'),
              DBusArgumentDirection.in_,
              name: 'width',
            ),
            DBusIntrospectArgument(
              DBusSignature('i'),
              DBusArgumentDirection.in_,
              name: 'height',
            ),
            DBusIntrospectArgument(
              DBusSignature('b'),
              DBusArgumentDirection.out,
              name: 'ok',
            ),
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'message',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'GetMonitorLayout',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'json',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'ShowIndicator',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.in_,
              name: 'event_json',
            ),
            DBusIntrospectArgument(
              DBusSignature('u'),
              DBusArgumentDirection.in_,
              name: 'age_ms',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'HideIndicator',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('b'),
              DBusArgumentDirection.out,
              name: 'shown',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'GetIndicatorState',
          args: <DBusIntrospectArgument>[
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.out,
              name: 'json',
            ),
          ],
        ),
      ],
    ),
  ];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface != null &&
        methodCall.interface != kWindowControlService) {
      return DBusMethodErrorResponse.unknownInterface();
    }

    if (_inFlight >= maxConcurrentRequests) {
      return DBusMethodErrorResponse('$kWindowControlService.Busy', <DBusValue>[
        const DBusString('too many concurrent requests'),
      ]);
    }

    _inFlight++;
    try {
      if (_delegate.restrictCallers) {
        final refusal = await _checkCaller(methodCall.sender);
        if (refusal != null) {
          return DBusMethodErrorResponse.accessDenied(refusal);
        }
      }
      return await _dispatch(methodCall);
    } finally {
      _inFlight--;
    }
  }

  Future<String?> _checkCaller(String? sender) async {
    final customVerifier = _verifyCaller;
    if (customVerifier != null) {
      return customVerifier(sender);
    }
    final bus = client;
    if (bus == null || sender == null || sender.isEmpty) {
      return '$kWindowControlService could not verify bus caller credentials';
    }
    try {
      final creds = await bus.getConnectionCredentials(sender);
      return evaluateCallerAccess(
        sender: sender,
        expectedUid: readCurrentProcessUid(),
        callerUid: creds.unixUserId,
        callerPid: creds.processId,
        readExeLink: readProcessExecutableLink,
        readProcUid: readProcessRealUid,
      );
    } on Object catch (error) {
      return '$kWindowControlService could not check caller $sender: $error';
    }
  }

  Future<DBusMethodResponse> _dispatch(DBusMethodCall methodCall) async {
    switch (methodCall.name) {
      case 'ListWindows':
        if (methodCall.values.isNotEmpty) {
          return DBusMethodErrorResponse.invalidArgs(
            'ListWindows takes no arguments',
          );
        }
        try {
          final json = await _delegate.listWindowsJson();
          return DBusMethodSuccessResponse(<DBusValue>[DBusString(json)]);
        } on Object catch (error) {
          return DBusMethodErrorResponse(
            '$kWindowControlService.Unavailable',
            <DBusValue>[DBusString(error.toString())],
          );
        }

      case 'GetMonitorLayout':
        if (methodCall.values.isNotEmpty) {
          return DBusMethodErrorResponse.invalidArgs(
            'GetMonitorLayout takes no arguments',
          );
        }
        try {
          final json = await _delegate.getMonitorLayoutJson();
          return DBusMethodSuccessResponse(<DBusValue>[DBusString(json)]);
        } on Object catch (error) {
          return DBusMethodErrorResponse(
            '$kWindowControlService.Unavailable',
            <DBusValue>[DBusString(error.toString())],
          );
        }

      case 'ActivateWindow':
        if (methodCall.values.length != 1 ||
            methodCall.values[0] is! DBusUint64) {
          return DBusMethodErrorResponse.invalidArgs(
            'ActivateWindow expects (t window_id)',
          );
        }
        final windowId = methodCall.values[0].asUint64();
        return _handleWindowOp(() => _delegate.activateWindow(windowId));

      case 'MoveWindow':
        if (methodCall.values.length != 3 ||
            methodCall.values[0] is! DBusUint64 ||
            methodCall.values[1] is! DBusInt32 ||
            methodCall.values[2] is! DBusInt32) {
          return DBusMethodErrorResponse.invalidArgs(
            'MoveWindow expects (t window_id, i x, i y)',
          );
        }
        final windowId = methodCall.values[0].asUint64();
        final x = methodCall.values[1].asInt32();
        final y = methodCall.values[2].asInt32();
        return _handleWindowOp(() => _delegate.moveWindow(windowId, x, y));

      case 'ResizeWindow':
        if (methodCall.values.length != 3 ||
            methodCall.values[0] is! DBusUint64 ||
            methodCall.values[1] is! DBusInt32 ||
            methodCall.values[2] is! DBusInt32) {
          return DBusMethodErrorResponse.invalidArgs(
            'ResizeWindow expects (t window_id, i width, i height)',
          );
        }
        final windowId = methodCall.values[0].asUint64();
        final width = methodCall.values[1].asInt32();
        final height = methodCall.values[2].asInt32();
        return _handleWindowOp(
          () => _delegate.resizeWindow(windowId, width, height),
        );

      case 'ShowIndicator':
        if (methodCall.values.length != 2 ||
            methodCall.values[0] is! DBusString ||
            methodCall.values[1] is! DBusUint32) {
          return DBusMethodErrorResponse.invalidArgs(
            'ShowIndicator expects (s event_json, u age_ms)',
          );
        }
        return DBusMethodSuccessResponse();

      case 'HideIndicator':
        if (methodCall.values.isNotEmpty) {
          return DBusMethodErrorResponse.invalidArgs(
            'HideIndicator takes no arguments',
          );
        }
        return DBusMethodSuccessResponse(<DBusValue>[const DBusBoolean(false)]);

      case 'GetIndicatorState':
        if (methodCall.values.isNotEmpty) {
          return DBusMethodErrorResponse.invalidArgs(
            'GetIndicatorState takes no arguments',
          );
        }
        final stateJson = jsonEncode(const <String, Object?>{
          'shown': false,
          'backend': 'denial',
          'supported': false,
        });
        return DBusMethodSuccessResponse(<DBusValue>[DBusString(stateJson)]);

      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Future<DBusMethodResponse> _handleWindowOp(
    Future<WindowOpResult> Function() action,
  ) async {
    try {
      final result = await action();
      return DBusMethodSuccessResponse(<DBusValue>[
        DBusBoolean(result.ok),
        DBusString(result.message),
      ]);
    } on Object catch (error) {
      return DBusMethodSuccessResponse(<DBusValue>[
        const DBusBoolean(false),
        DBusString(error.toString()),
      ]);
    }
  }
}

/// Manages a dedicated session D-Bus connection for [WindowControlDBusObject].
final class WindowControlDBusServer {
  WindowControlDBusServer({
    required WindowControlDelegate delegate,
    DBusClient Function()? createClient,
    CallerVerifier? verifyCaller,
    void Function(String message)? onLog,
  }) : _delegate = delegate,
       _createClient = createClient ?? DBusClient.session,
       _verifyCaller = verifyCaller,
       _onLog = onLog;

  final WindowControlDelegate _delegate;
  final DBusClient Function() _createClient;
  final CallerVerifier? _verifyCaller;
  final void Function(String message)? _onLog;

  DBusClient? _client;
  WindowControlDBusObject? _object;
  final List<String> _ownedNames = <String>[];
  Future<void> _lifecycle = Future<void>.value();

  bool get isRunning => _client != null;

  /// Starts exporting the WindowControl object and acquiring bus names.
  Future<void> start() {
    _lifecycle = _lifecycle.then((_) => _startLocked());
    return _lifecycle;
  }

  /// Releases bus names, unregisters the object, and closes the connection.
  Future<void> stop() {
    _lifecycle = _lifecycle.then((_) => _stopLocked());
    return _lifecycle;
  }

  Future<void> _startLocked() async {
    if (_client != null) {
      return;
    }
    final client = _createClient();
    final object = WindowControlDBusObject(
      delegate: _delegate,
      verifyCaller: _verifyCaller,
    );
    final acquired = <String>[];
    var registered = false;
    try {
      await client.registerObject(object);
      registered = true;
      for (final name in const <String>[
        kGnomeShellBusName,
        kWindowControlService,
      ]) {
        final reply = await client.requestName(
          name,
          flags: const <DBusRequestNameFlag>{DBusRequestNameFlag.doNotQueue},
        );
        if (reply != DBusRequestNameReply.primaryOwner &&
            reply != DBusRequestNameReply.alreadyOwner) {
          throw StateError(
            '$name is already owned ($reply); compatibility bridge not started',
          );
        }
        acquired.add(name);
      }
      _client = client;
      _object = object;
      _ownedNames
        ..clear()
        ..addAll(acquired);
      _onLog?.call(
        'Computer Use Linux for Denial D-Bus bridge ready on '
        '$kWindowControlService',
      );
    } on Object catch (error) {
      _onLog?.call('Computer Use Linux for Denial D-Bus bridge error: $error');
      for (final name in acquired.reversed) {
        try {
          await client.releaseName(name);
        } on Object {
          // Best-effort cleanup during startup rollback.
        }
      }
      if (registered) {
        try {
          await client.unregisterObject(object);
        } on Object {
          // Best-effort cleanup during startup rollback.
        }
      }
      try {
        await client.close();
      } on Object {
        // Best-effort cleanup during startup rollback.
      }
    }
  }

  Future<void> _stopLocked() async {
    final client = _client;
    final object = _object;
    final names = List<String>.of(_ownedNames);
    _client = null;
    _object = null;
    _ownedNames.clear();

    if (client == null) {
      return;
    }
    for (final name in names.reversed) {
      try {
        await client.releaseName(name);
      } on Object {
        // Best-effort release on shutdown.
      }
    }
    if (object != null) {
      try {
        await client.unregisterObject(object);
      } on Object {
        // Best-effort unregister on shutdown.
      }
    }
    try {
      await client.close();
    } on Object {
      // Best-effort close on shutdown.
    }
  }
}

// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:computer_use_linux_denial/src/caller_policy.dart';

void _expect(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError('$label: expected <$expected>, got <$actual>');
  }
}

void main() {
  // Executable basename matching (mirrors upstream extension.js).
  _expect(
    isAllowedCallerExecutable('/usr/bin/computer-use-linux'),
    true,
    'system binary',
  );
  _expect(
    isAllowedCallerExecutable('/usr/bin/computer-use-linux (deleted)'),
    true,
    'upgraded running binary',
  );
  _expect(
    isAllowedCallerExecutable(
      '/home/user/.local/lib/node_modules/@agent-sh/computer-use-linux/npm/bin/computer-use-linux-linux-arm64',
    ),
    true,
    'npm arm64 binary',
  );
  _expect(
    isAllowedCallerExecutable('/usr/bin/computer-use-linux-indicator'),
    true,
    'indicator helper',
  );
  _expect(isAllowedCallerExecutable('/usr/bin/gdbus'), false, 'reject gdbus');
  _expect(
    isAllowedCallerExecutable('/tmp/computer-use-linux/evil'),
    false,
    'directory name does not match basename',
  );
  _expect(isAllowedCallerExecutable(''), false, 'empty path');

  // /proc/<pid>/status UID parsing.
  _expect(
    parseRealUidFromProcStatus(
      'Name:\tdeniald\nUid:\t1000\t1000\t1000\t1000\n',
    ),
    1000,
    'parse uid',
  );
  _expect(parseRealUidFromProcStatus('Name:\tdeniald\n'), null, 'missing uid');

  // Full caller access evaluation.
  _expect(
    evaluateCallerAccess(
      sender: ':1.42',
      expectedUid: 1000,
      callerUid: 1000,
      callerPid: 1234,
      readExeLink: (_) => '/usr/bin/computer-use-linux',
      readProcUid: (_) => 1000,
    ),
    null,
    'valid caller allowed',
  );

  final wrongUser = evaluateCallerAccess(
    sender: ':1.43',
    expectedUid: 1000,
    callerUid: 1001,
    callerPid: 1234,
    readExeLink: (_) => '/usr/bin/computer-use-linux',
  );
  _expect(wrongUser != null, true, 'different UID refused');

  final missingPid = evaluateCallerAccess(
    sender: ':1.44',
    expectedUid: 1000,
    callerUid: 1000,
    callerPid: null,
    readExeLink: (_) => '/usr/bin/computer-use-linux',
  );
  _expect(missingPid != null, true, 'missing PID refused');

  final wrongBinary = evaluateCallerAccess(
    sender: ':1.45',
    expectedUid: 1000,
    callerUid: 1000,
    callerPid: 1234,
    readExeLink: (_) => '/usr/bin/busctl',
    readProcUid: (_) => 1000,
  );
  _expect(wrongBinary != null, true, 'non-computer-use-linux binary refused');

  final uidMismatchAtRead = evaluateCallerAccess(
    sender: ':1.46',
    expectedUid: 1000,
    callerUid: 1000,
    callerPid: 1234,
    readExeLink: (_) => '/usr/bin/computer-use-linux',
    readProcUid: (_) => 0,
  );
  _expect(uidMismatchAtRead != null, true, 'PID reuse UID mismatch refused');

  print('caller_policy_test: 14 checks passed');
}

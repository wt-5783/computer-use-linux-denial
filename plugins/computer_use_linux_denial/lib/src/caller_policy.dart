// SPDX-License-Identifier: GPL-3.0-or-later

/// Defense-in-depth caller verification for the WindowControl D-Bus surface.
///
/// Mirrors the upstream computer-use-linux GNOME Shell extension policy:
/// only same-user processes whose executable file name starts with
/// `computer-use-linux` are allowed when caller restriction is enabled.
/// The Unix account remains the security boundary.
library;

import 'dart:io';

/// Service name used in refusal messages.
const String kCallerPolicyServiceName =
    'dev.avifenesh.ComputerUseLinux.WindowControl';

/// Required executable basename prefix matching upstream extension.js.
const String kAllowedCallerExecutablePrefix = 'computer-use-linux';

/// Returns whether [executablePath] belongs to a `computer-use-linux` binary.
///
/// Linux appends ` (deleted)` to `/proc/<pid>/exe` when an executable is
/// replaced during an in-place upgrade; that suffix is stripped before
/// checking the basename.
bool isAllowedCallerExecutable(String executablePath) {
  var normalized = executablePath;
  const deletedSuffix = ' (deleted)';
  if (normalized.endsWith(deletedSuffix)) {
    normalized = normalized.substring(
      0,
      normalized.length - deletedSuffix.length,
    );
  }
  final slash = normalized.lastIndexOf('/');
  final basename = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  return basename.startsWith(kAllowedCallerExecutablePrefix);
}

/// Parses the real Unix UID from `/proc/<pid>/status` contents.
int? parseRealUidFromProcStatus(String statusContents) {
  for (final line in statusContents.split('\n')) {
    if (!line.startsWith('Uid:')) {
      continue;
    }
    final fields = line.substring(4).trim().split(RegExp(r'\s+'));
    if (fields.isEmpty) {
      return null;
    }
    return int.tryParse(fields.first);
  }
  return null;
}

/// Reads the current process real UID from `/proc/self/status`.
int? readCurrentProcessUid() {
  try {
    return parseRealUidFromProcStatus(
      File('/proc/self/status').readAsStringSync(),
    );
  } on FileSystemException {
    return null;
  }
}

/// Reads `/proc/<pid>/exe` without resolving through deleted targets.
String? readProcessExecutableLink(int pid) {
  try {
    return Link('/proc/$pid/exe').targetSync();
  } on FileSystemException {
    return null;
  }
}

/// Reads the real UID of [pid] from `/proc/<pid>/status`.
int? readProcessRealUid(int pid) {
  try {
    return parseRealUidFromProcStatus(
      File('/proc/$pid/status').readAsStringSync(),
    );
  } on FileSystemException {
    return null;
  }
}

/// Evaluates whether a D-Bus caller may invoke WindowControl methods.
///
/// Returns `null` when allowed, or a human-readable refusal reason otherwise.
String? evaluateCallerAccess({
  required String? sender,
  required int? expectedUid,
  required int? callerUid,
  required int? callerPid,
  required String? Function(int pid) readExeLink,
  int? Function(int pid)? readProcUid,
}) {
  final senderLabel = sender ?? '<unknown>';
  if (expectedUid == null) {
    return '$kCallerPolicyServiceName could not determine its own Unix user ID';
  }
  if (callerUid == null || callerUid != expectedUid) {
    return '$kCallerPolicyServiceName serves only its own user; '
        '$senderLabel runs as another user';
  }
  if (callerPid == null || callerPid <= 0) {
    return '$kCallerPolicyServiceName could not resolve the process of '
        '$senderLabel';
  }
  final executable = readExeLink(callerPid);
  if (executable == null || executable.isEmpty) {
    return '$kCallerPolicyServiceName could not read executable of '
        '$senderLabel (pid $callerPid)';
  }
  if (readProcUid != null) {
    final currentProcUid = readProcUid(callerPid);
    if (currentProcUid != null && currentProcUid != expectedUid) {
      return '$kCallerPolicyServiceName detected process ownership mismatch '
          'for $senderLabel';
    }
  }
  if (!isAllowedCallerExecutable(executable)) {
    return '$kCallerPolicyServiceName serves only '
        '$kAllowedCallerExecutablePrefix executables; '
        '$senderLabel runs $executable';
  }
  return null;
}

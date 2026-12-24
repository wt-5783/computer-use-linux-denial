// SPDX-License-Identifier: GPL-3.0-or-later

/// Plugin settings options persisted in Denial's settings document.
library;

import 'package:denial_flutter_sdk/plugin_settings.dart';

/// Enables or disables the session D-Bus WindowControl compatibility bridge.
const bridgeEnabledOption = SwitchOption(
  'computer_use_linux_denial.enabled',
  initial: true,
);

/// Restricts WindowControl D-Bus callers to same-user `computer-use-linux*`
/// executables (mirroring upstream extension defense-in-depth).
const restrictCallersOption = SwitchOption(
  'computer_use_linux_denial.restrictCallers',
  initial: true,
);

/// Builds the rows displayed in Denial Settings -> Plugins.
List<SettingsRow> buildComputerUseSettingsRows() => const <SettingsRow>[
  SettingsRow(
    bridgeEnabledOption,
    label: 'Enable window-control D-Bus bridge',
    description:
        'Expose native window IDs, PIDs, geometry, focus, move, and resize '
        'for computer-use-linux.',
  ),
  SettingsRow(
    restrictCallersOption,
    label: 'Restrict callers to computer-use-linux',
    description:
        'Allow only same-user computer-use-linux executables on the session '
        'bus (turn off only for local D-Bus debugging).',
  ),
];

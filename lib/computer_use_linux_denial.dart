// SPDX-License-Identifier: GPL-3.0-or-later

/// Denial plugin providing native window control for `computer-use-linux`.
@Plugin()
library;

import 'dart:async';

import 'package:denial_flutter_sdk/plugin_settings.dart';
import 'package:denial_flutter_sdk/settings.dart';
import 'package:denial_flutter_sdk/surfaces.dart';
import 'package:denial_sdk/composition.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/dbus_service.dart';
import 'src/settings.dart';
import 'src/window_controller.dart';

export 'src/settings.dart' show bridgeEnabledOption, restrictCallersOption;

/// Exposes plugin options under Denial Settings -> Plugins.
@Provides(ShellSettingsPage)
final class ComputerUseSettingsPage implements ShellSettingsPage {
  const ComputerUseSettingsPage();

  @override
  String get id => 'computer_use_linux_denial.settings';

  @override
  String title(BuildContext context) => 'Computer Use Linux';

  @override
  List<SettingsRow> rows(BuildContext context) =>
      buildComputerUseSettingsRows();
}

/// Mounts a zero-paint, non-interactive lifecycle host on the main output to
/// serve the WindowControl D-Bus interface directly from Denial.
@Provides(ShellSurface)
final class ComputerUseBridgeSurface implements ShellSurface {
  const ComputerUseBridgeSurface();

  @override
  String get id => 'computer_use_linux_denial.endpoint';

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
      _BridgeHost(surface: surface);
}

class _BridgeHost extends ConsumerStatefulWidget {
  const _BridgeHost({required this.surface});

  final ShellSurfaceContext surface;

  @override
  ConsumerState<_BridgeHost> createState() => _BridgeHostState();
}

class _BridgeHostState extends ConsumerState<_BridgeHost> {
  late final DenialWindowController _controller;
  late final WindowControlDBusServer _server;
  bool _restrictCallers = restrictCallersOption.initial;
  bool _enabled = bridgeEnabledOption.initial;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(shellSettingsProvider);
    _enabled = bridgeEnabledOption.read(settings);
    _restrictCallers = restrictCallersOption.read(settings);
    _controller = DenialWindowController(
      ref: ref,
      readEnvironment: () => widget.surface.environment,
      isMounted: () => mounted,
      readRestrictCallers: () => _restrictCallers,
    );
    _controller.start();
    _server = WindowControlDBusServer(delegate: _controller, onLog: debugPrint);
    if (_enabled) {
      unawaited(_server.start());
    }
  }

  @override
  void dispose() {
    unawaited(_server.stop());
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = bridgeEnabledOption.watch(ref);
    final restrictCallers = restrictCallersOption.watch(ref);
    _restrictCallers = restrictCallers;
    if (enabled != _enabled) {
      _enabled = enabled;
      if (enabled) {
        unawaited(_server.start());
      } else {
        unawaited(_server.stop());
      }
    }
    return const IgnorePointer(child: SizedBox.shrink());
  }
}

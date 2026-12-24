// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:io' show InternetAddress;

import 'package:flutter_tools/src/commands/attach.dart';
import 'package:flutter_tools/src/device.dart';
import 'package:flutter_tools/src/project.dart';

import '../tvos_device.dart';
import '../tvos_plugins.dart';

/// `flutter-tvos attach`.
///
/// An app on a physical Apple TV can be named in four ways. Each has to end at a
/// port on this Mac, because the app's VM Service refuses requests sent to the
/// Apple TV's address:
///
///  * not at all: [TvosDevice.getVMServiceDiscoveryForAttach] looks for it.
///  * by a port of the Apple TV: it is looked for by that port.
///  * by the address `flutter-tvos run` prints, which is on this Mac already.
///  * by its address on the Apple TV, which is relayed.
///
/// Upstream looks for a port as well, but only when the device is an `IOSDevice`
/// without a cable. For any other it has the port forwarded, with no word about
/// the address it was given.
class TvosAttachCommand extends AttachCommand {
  TvosAttachCommand({
    required super.buildSystem,
    required super.buildTargets,
    required super.toolContext,
    required super.xcode,
    super.hotRunnerFactory,
    super.verboseHelp,
  });

  /// The address on this Mac for the one given with `--debug-url`.
  Uri? _localUri;

  /// The port to look for on the network, given without a usable address.
  int? _portOnAppleTv;

  Device? _device;

  /// The device, the same one every time.
  ///
  /// Upstream looks it up again when it attaches. A lookup makes a new
  /// [TvosDevice], and what [validateCommand] forwards belongs to the one it was
  /// given: that is the one the runner has to dispose.
  @override
  Future<Device?> findTargetDevice({bool includeDevicesUnsupportedByProject = false}) async =>
      _device ??= await super.findTargetDevice(
        includeDevicesUnsupportedByProject: includeDevicesUnsupportedByProject,
      );

  @override
  Future<void> validateCommand() async {
    final FlutterProject project = FlutterProject.current();
    await ensureReadyForTvosTooling(project, beforePubGet: true);
    await super.validateCommand();

    final Uri? uri = super.debugUri;
    final int? port = super.debugPort;
    if (uri == null && port == null) {
      return;
    }
    final Device? device = await findTargetDevice();
    if (device is! TvosDevice || device.isSimulator) {
      return;
    }
    if (uri == null || uri.host == InternetAddress.anyIPv4.address) {
      // The app's own log says 0.0.0.0: it listens on every address it has.
      _portOnAppleTv = uri?.port ?? port;
    } else if (_isOnThisMac(uri.host)) {
      _localUri = uri;
    } else {
      _localUri = await device.relayVmService(uri, hostPort: super.hostVmservicePort);
    }
  }

  static bool _isOnThisMac(String host) =>
      host == 'localhost' || (InternetAddress.tryParse(host)?.isLoopback ?? false);

  @override
  Uri? get debugUri => _portOnAppleTv == null ? _localUri ?? super.debugUri : null;

  @override
  int? get debugPort => _portOnAppleTv == null ? super.debugPort : null;

  @override
  int? get deviceVmservicePort => _portOnAppleTv ?? super.deviceVmservicePort;

  /// The port in [_localUri] is one of this Mac, so there is none to forward.
  @override
  int? get hostVmservicePort => _localUri?.port ?? super.hostVmservicePort;
}

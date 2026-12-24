// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// `flutter-tvos attach`, up to the address the tool connects to. The commands
// run whole, so that a change in how upstream uses `--debug-url` and
// `--debug-port` shows here.

import 'dart:async';
import 'dart:io' show InternetAddress, ServerSocket, Socket, SocketException;

import 'package:file/memory.dart';
import 'package:flutter_tools/src/base/file_system.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/cache.dart';
import 'package:flutter_tools/src/commands/attach.dart';
import 'package:flutter_tools/src/device.dart';
import 'package:flutter_tools/src/isolated/build_targets.dart';
import 'package:flutter_tools/src/mdns_discovery.dart';
import 'package:flutter_tools/src/resident_runner.dart';
import 'package:flutter_tools/src/run_hot.dart';
import 'package:flutter_tvos/commands/attach.dart';
import 'package:flutter_tvos/tvos_device.dart';
import 'package:flutter_tvos/tvos_vm_service_forward.dart';
import 'package:test/fake.dart';

import '../src/context.dart';
import '../src/fake_devices.dart';
import '../src/test_flutter_command_runner.dart';
import '../src/tool_dependencies.dart';

/// Where the Apple TV of these tests is. This machine stands in for it.
const _appleTvAddress = '192.168.1.50';

void main() {
  final String loopback = InternetAddress.loopbackIPv4.address;

  late FileSystem fileSystem;
  late BufferLogger logger;
  late _Devices devices;
  late _FakeMDns mdns;
  late ServerSocket appleTv;
  late int connections;

  /// The addresses that ports of this Mac were forwarded to.
  late List<String> forwardedTo;

  /// The device that [attach] gave to the runner, which disposes it.
  late Device attachedTo;

  setUp(() async {
    Cache.disableLocking();
    fileSystem = MemoryFileSystem.test();
    fileSystem.file('lib/main.dart').createSync(recursive: true);
    logger = BufferLogger.test();
    // Listens as the app on the Apple TV would.
    connections = 0;
    appleTv = await ServerSocket.bind(loopback, 0);
    appleTv.listen((Socket client) {
      connections++;
      client.destroy();
    });
    addTearDown(appleTv.close);
    forwardedTo = <String>[];
    mdns = _FakeMDns(appleTv.port);
    devices = _Devices(logger: logger);
  });

  TvosDevice lookUp({required bool isSimulator}) {
    final device = _SupportedTvosDevice(
      'atv-id',
      name: 'Apple TV',
      logger: logger,
      isSimulator: isSimulator,
    );
    addTearDown(device.dispose);
    if (device.portForwarder case final TvosDevicePortForwarder forwarder) {
      forwarder.openRelay =
          ({
            required String deviceHost,
            required int devicePort,
            int hostPort = 0,
            void Function(Object error)? onUnreachable,
          }) {
            forwardedTo.add(deviceHost);
            return TvosVmServiceForward.start(
              deviceHost: loopback,
              devicePort: devicePort,
              hostPort: hostPort,
            );
          };
    }
    return device;
  }

  void addDevice({bool isSimulator = false}) {
    devices.lookUp = () => lookUp(isSimulator: isSimulator);
  }

  /// Runs `attach` with [arguments] and returns where it connects to.
  Future<Uri> attach(List<String> arguments) async {
    final runners = _HotRunners();
    await createTestCommandRunner(
      TvosAttachCommand(
        buildSystem: contextToolDependencies().buildSystem,
        buildTargets: const BuildTargetsImpl(),
        toolContext: contextToolDependencies().toolContext,
        xcode: null,
        hotRunnerFactory: runners,
      ),
    ).run(<String>['attach', ...arguments]);
    attachedTo = runners.devices.single.device!;
    return (await runners.devices.single.vmServiceUri)!;
  }

  /// Whether a connection to [uri] ends up at the app on the Apple TV.
  Future<bool> leadsToTheApp(Uri uri) async {
    final before = connections;
    final Socket client = await Socket.connect(uri.host, uri.port);
    try {
      await client.drain<void>();
    } on SocketException {
      // Reset instead of closed.
    }
    client.destroy();
    return connections == before + 1;
  }

  void testAttach(String description, Future<void> Function() body) => testUsingContext(
    description,
    body,
    overrides: <Type, Generator>{
      DeviceManager: () => devices,
      FileSystem: () => fileSystem,
      Logger: () => logger,
      MDnsVmServiceDiscovery: () => mdns,
      ProcessManager: () => FakeProcessManager.any(),
    },
  );

  group('attach to an app on an Apple TV', () {
    testAttach('looks for it when no address is given', () async {
      addDevice();
      final Uri uri = await attach(<String>['--app-id', 'com.example.app']);
      expect(mdns.askedFor, <Object?>['com.example.app', null]);
      expect((uri.host, uri.path), (loopback, '/aBcD=/'));
      expect(uri.port, isNot(appleTv.port));
      expect(forwardedTo, <String>[_appleTvAddress]);
      expect(await leadsToTheApp(uri), isTrue);
    });

    testAttach('relays its address on the network', () async {
      addDevice();
      final Uri uri = await attach(<String>[
        '--debug-url',
        'http://$_appleTvAddress:${appleTv.port}/tOkEn=/',
      ]);
      expect(mdns.askedFor, isNull, reason: 'there is nothing to look for');
      expect((uri.host, uri.path), (loopback, '/tOkEn=/'));
      // Of the device the runner has, or nothing would close it.
      expect(uri.port, attachedTo.portForwarder!.forwardedPorts.single.hostPort);
      expect(forwardedTo, <String>[_appleTvAddress]);
      expect(await leadsToTheApp(uri), isTrue);
    });

    testAttach('uses the address that `run` prints as it is', () async {
      addDevice();
      for (final host in <String>[loopback, 'localhost']) {
        final Uri uri = await attach(<String>['--debug-url', 'http://$host:56342/tOkEn=/']);
        expect(uri, Uri.parse('http://$host:56342/tOkEn=/'));
      }
      // Those ports belong to this Mac. The Apple TV has nothing there.
      expect(forwardedTo, isEmpty);
      expect(mdns.askedFor, isNull);
    });

    testAttach('looks for the port when that is all there is', () async {
      addDevice();
      for (final arguments in <List<String>>[
        <String>['--debug-port', '${appleTv.port}'],
        <String>['--device-vmservice-port', '${appleTv.port}'],
        // About this Mac's address, not about that of the Apple TV.
        <String>['--ipv6', '--debug-port', '${appleTv.port}'],
        // As the app's own log has it.
        <String>['--debug-url', 'http://0.0.0.0:${appleTv.port}/tOkEn=/'],
      ]) {
        mdns.askedFor = null;
        final Uri uri = await attach(arguments);
        expect(mdns.askedFor, <Object?>[null, appleTv.port], reason: '$arguments');
        expect((uri.host, uri.path), (loopback, '/aBcD=/'));
        expect(await leadsToTheApp(uri), isTrue);
      }
    });

    testAttach('listens on --host-vmservice-port', () async {
      addDevice();
      final ServerSocket free = await ServerSocket.bind(loopback, 0);
      final int port = free.port;
      await free.close();
      for (final arguments in <List<String>>[
        <String>[],
        <String>['--debug-url', 'http://$_appleTvAddress:${appleTv.port}/tOkEn=/'],
      ]) {
        // With DDS in between the option is for DDS, as in any Flutter project.
        final Uri uri = await attach(<String>[
          '--no-dds',
          '--host-vmservice-port',
          '$port',
          ...arguments,
        ]);
        expect(uri.port, port, reason: '$arguments');
        expect(await leadsToTheApp(uri), isTrue);
        await attachedTo.dispose();
      }
    });
  });

  testAttach('attach to an app on a simulator uses the address it is given', () async {
    addDevice(isSimulator: true);
    expect(
      await attach(<String>['--debug-url', 'http://127.0.0.1:56342/tOkEn=/']),
      Uri.parse('http://127.0.0.1:56342/tOkEn=/'),
    );
    expect(await attach(<String>['--debug-port', '56342']), Uri.parse('http://127.0.0.1:56342/'));
    expect(mdns.askedFor, isNull);
  });
}

class _SupportedTvosDevice extends TvosDevice {
  _SupportedTvosDevice(
    super.id, {
    required super.name,
    required super.logger,
    required super.isSimulator,
  });

  @override
  bool isSupportedForProject(Object? flutterProject) => true;
}

class _Devices extends DeviceManager {
  _Devices({required super.logger});

  late Device Function() lookUp;

  /// A new object for the same device each time, as `TvosDeviceManager` has it.
  @override
  List<DeviceDiscovery> get deviceDiscoverers => <DeviceDiscovery>[
    FakePollingDeviceDiscovery()..addDevice(lookUp()),
  ];
}

/// Finds one app, on [port] of the Apple TV.
class _FakeMDns extends Fake implements MDnsVmServiceDiscovery {
  _FakeMDns(this.port);

  final int port;

  /// The app and the port that were asked for, or null if nothing was.
  List<Object?>? askedFor;

  @override
  Future<Uri?> getVMServiceUriForAttach(
    String? applicationId,
    Device device, {
    int? deviceVmservicePort,
    int? hostVmservicePort,
    bool throwOnError = true,
    Duration timeout = const Duration(minutes: 10),
    bool useDeviceIPAsHost = false,
    bool usesIpv6 = false,
  }) async {
    expect(useDeviceIPAsHost, isTrue);
    expect(usesIpv6, isFalse, reason: 'the app listens on 0.0.0.0');
    askedFor = <Object?>[applicationId, deviceVmservicePort];
    return Uri.parse('http://$_appleTvAddress:$port/aBcD=/');
  }
}

/// Keeps what the command hands to the runner, which ends at once.
class _HotRunners extends Fake implements HotRunnerFactory {
  late List<FlutterDevice> devices;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #build) {
      devices = invocation.positionalArguments.single as List<FlutterDevice>;
      return _HotRunner();
    }
    return super.noSuchMethod(invocation);
  }
}

class _HotRunner extends Fake implements HotRunner {
  @override
  Future<int> attach({
    Completer<DebugConnectionInfo>? connectionInfoCompleter,
    Completer<void>? appStartedCompleter,
    bool enableDevTools = false,
    bool needsFullRestart = true,
  }) async => 0;
}

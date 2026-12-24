// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io' show InternetAddress, OSError, ServerSocket, Socket, SocketException;

import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/base/version.dart';
import 'package:flutter_tools/src/build_info.dart';
import 'package:flutter_tools/src/device.dart';
import 'package:flutter_tools/src/device_port_forwarder.dart';
import 'package:flutter_tools/src/device_vm_service_discovery_for_attach.dart';
import 'package:flutter_tools/src/ios/xcodeproj.dart';
import 'package:flutter_tools/src/macos/xcode.dart';
import 'package:flutter_tools/src/mdns_discovery.dart';
import 'package:flutter_tvos/tvos_device.dart';
import 'package:flutter_tvos/tvos_emulator.dart';
import 'package:flutter_tvos/tvos_vm_service_forward.dart';
import 'package:test/fake.dart';

import '../src/common.dart';
import '../src/context.dart';
import '../src/fake_process_manager.dart';

void main() {
  group('TvosEmulator.parseDevicectlOutput', () {
    testWithoutContext('parses physical Apple TV from devicectl JSON', () {
      const jsonOutput = '''
{
  "result": {
    "devices": [
      {
        "identifier": "00001234-ABCDEFGH1234",
        "deviceProperties": {
          "name": "Living Room Apple TV",
          "osVersionNumber": "17.1"
        },
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "physical",
          "marketingName": "Apple TV 4K (3rd generation)"
        }
      }
    ]
  },
  "info": {
    "outcome": "success"
  }
}
''';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, hasLength(1));
      expect(devices.first.id, equals('00001234-ABCDEFGH1234'));
      expect(devices.first.name, equals('Living Room Apple TV'));
      expect(devices.first.isSimulator, isFalse);
    });

    testWithoutContext('filters out non-tvOS devices', () {
      const jsonOutput = '''
{
  "result": {
    "devices": [
      {
        "identifier": "iphone-udid-1234",
        "deviceProperties": {
          "name": "My iPhone"
        },
        "hardwareProperties": {
          "platform": "iOS",
          "reality": "physical",
          "marketingName": "iPhone 15 Pro"
        }
      },
      {
        "identifier": "appletv-udid-5678",
        "deviceProperties": {
          "name": "Apple TV"
        },
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "physical",
          "marketingName": "Apple TV 4K"
        }
      }
    ]
  }
}
''';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, hasLength(1));
      expect(devices.first.id, equals('appletv-udid-5678'));
    });

    testWithoutContext('filters out virtual devices', () {
      const jsonOutput = '''
{
  "result": {
    "devices": [
      {
        "identifier": "sim-udid-1234",
        "deviceProperties": {
          "name": "Apple TV Simulator"
        },
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "virtual",
          "marketingName": "Apple TV 4K Simulator"
        }
      }
    ]
  }
}
''';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, isEmpty);
    });

    testWithoutContext('returns empty list for empty devices array', () {
      const jsonOutput = '{"result": {"devices": []}}';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, isEmpty);
    });

    testWithoutContext('returns empty list when result is missing', () {
      const jsonOutput = '{"info": {"outcome": "success"}}';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, isEmpty);
    });

    testWithoutContext('filters out paired-but-offline devices (tunnelState=unavailable)', () {
      const jsonOutput = '''
{
  "result": {
    "devices": [
      {
        "identifier": "online-atv-udid",
        "deviceProperties": {
          "name": "Living Room Apple TV"
        },
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "physical",
          "marketingName": "Apple TV 4K"
        },
        "connectionProperties": {
          "tunnelState": "connected"
        }
      },
      {
        "identifier": "offline-atv-udid",
        "deviceProperties": {
          "name": "Entertainment Room"
        },
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "physical",
          "marketingName": "Apple TV 4K"
        },
        "connectionProperties": {
          "tunnelState": "unavailable"
        }
      }
    ]
  }
}
''';
      final logger = BufferLogger.test();
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(jsonOutput, logger);

      expect(devices, hasLength(1));
      expect(devices.first.id, equals('online-atv-udid'));
      // The offline device should be logged as a trace message.
      expect(logger.traceText, contains('Entertainment Room'));
    });

    testWithoutContext('falls back to marketingName when name is missing', () {
      const jsonOutput = '''
{
  "result": {
    "devices": [
      {
        "identifier": "atv-udid",
        "hardwareProperties": {
          "platform": "tvOS",
          "reality": "physical",
          "marketingName": "Apple TV 4K (3rd generation) Wi-Fi"
        }
      }
    ]
  }
}
''';
      final List<TvosDevice> devices = TvosEmulator.parseDevicectlOutput(
        jsonOutput,
        BufferLogger.test(),
      );

      expect(devices, hasLength(1));
      expect(devices.first.name, equals('Apple TV 4K (3rd generation) Wi-Fi'));
    });
  });

  group('TvosPhysicalDeviceLogReader', () {
    final processManager = FakeProcessManager.empty();

    for (final ({String name, bool authCodes, bool originCheck, List<String> flags}) launch in [
      (
        name: 'both VM Service protections',
        authCodes: false,
        originCheck: false,
        flags: <String>[],
      ),
      (
        name: 'the token switched off only when that is asked for',
        authCodes: true,
        originCheck: false,
        flags: <String>['--disable-service-auth-codes'],
      ),
      (
        name: 'the origin check switched off and the token kept',
        authCodes: false,
        originCheck: true,
        flags: <String>['--disable-service-origin-check'],
      ),
    ]) {
      testUsingContext('launches with ${launch.name}', () async {
        processManager.addCommand(
          FakeCommand(
            command: <String>[
              'script',
              '-t',
              '0',
              '/dev/null',
              'xcrun',
              'devicectl',
              'device',
              'process',
              'launch',
              '--device',
              'device-id',
              '--console',
              '--environment-variables',
              '{"OS_ACTIVITY_DT_MODE": "enable"}',
              'com.example.app',
              '--enable-dart-profiling',
              ...launch.flags,
              '--vm-service-host=0.0.0.0',
            ],
          ),
        );
        final reader = TvosPhysicalDeviceLogReader('test', logger: BufferLogger.test());
        addTearDown(reader.dispose);

        await reader.startLogStreamForBundle(
          'device-id',
          'com.example.app',
          disableServiceAuthCodes: launch.authCodes,
          disableServiceOriginCheck: launch.originCheck,
        );

        expect(processManager, hasNoRemainingExpectations);
      }, overrides: <Type, Generator>{ProcessManager: () => processManager});
    }

    testWithoutContext('emits lines to log stream', () async {
      final reader = TvosPhysicalDeviceLogReader('test', logger: BufferLogger.test());
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      reader.processLogLine(
        'flutter: The Dart VM service is listening on http://127.0.0.1:12345/abc=/',
      );
      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('Dart VM service'));

      reader.dispose();
    });

    testWithoutContext('emits non-noise lines to log stream', () async {
      final reader = TvosPhysicalDeviceLogReader('test', logger: BufferLogger.test());
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      reader.processLogLine('Some debug output');
      reader.processLogLine('flutter: Hello!');
      reader.processLogLine('Another line');
      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(3));

      reader.dispose();
    });

    testWithoutContext('suppresses devicectl progress chatter', () async {
      final testLogger = BufferLogger.test();
      final reader = TvosPhysicalDeviceLogReader('test', logger: testLogger);
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      // These patterns come from `script -t 0 /dev/null` wrapping devicectl.
      reader.processLogLine('Script started, output file is /dev/null');
      reader.processLogLine('07:49:03  Acquired tunnel connection to device.');
      reader.processLogLine('07:49:03  Enabling developer mode throttling override.');
      reader.processLogLine('07:49:04  Establishing a tunnel connection to the device.');
      reader.processLogLine('07:49:05  Resolved tunnel endpoint.');
      reader.processLogLine('Script done, output file is /dev/null');
      // System framework noise
      reader.processLogLine(
        '2026-04-25 07:49:05.123+0200 Runner[1234] [UIFocus] Focus update started',
      );
      // Empty line
      reader.processLogLine('');
      // This one should pass through
      reader.processLogLine('flutter: VM service listening on http://0.0.0.0:12345/abc=/');
      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('VM service'));

      reader.dispose();
    });

    testWithoutContext('suppresses Xcode/tvOS framework launch noise', () async {
      final testLogger = BufferLogger.test();
      final reader = TvosPhysicalDeviceLogReader('test', logger: testLogger);
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      // Xcode 16 SwiftUI Previews probing the debug dylib at launch.
      reader.processLogLine(
        '2026-05-02 11:21:47.987046+0200 Runner[2936:1497883] '
        '[PreviewsAgentExecutorLibrary] Looking up debug dylib relative path',
      );
      reader.processLogLine(
        '2026-05-02 11:21:47.987800+0200 Runner[2936:1497883] '
        '[PreviewsAgentExecutorLibrary] Opening debug dylib with `@rpath/Runner.debug.dylib`',
      );
      // tvOS state-restoration marker that the app never explicitly creates.
      reader.processLogLine(
        '2026-05-02 11:21:48.891334+0200 Runner[2936:1497883] '
        'Warning: Unable to create restoration in progress marker file',
      );
      // System cache layer rebuilding itself on first launch.
      reader.processLogLine(
        '2026-05-02 11:21:49.030171+0200 Runner[2936:1497883] '
        'fopen failed for data file: errno = 2 (No such file or directory)',
      );
      reader.processLogLine(
        '2026-05-02 11:21:49.030179+0200 Runner[2936:1497883] '
        'Errors found! Invalidating cache...',
      );
      // GameController.framework misreading the Siri Remote axis descriptor.
      reader.processLogLine('Axis min is a CFBoolean but expected a CFNumber');
      // OS hang tracker self-suppressing while the debugger is attached
      // — both the breadcrumb and its companion "do not track" notice.
      reader.processLogLine(
        '2026-05-02 11:21:54.413893+0200 Runner[2936:1497883] [] '
        'App is being debugged, do not track this hang',
      );
      reader.processLogLine(
        '2026-05-02 11:21:54.413893+0200 Runner[2936:1497883] [] '
        'Hang detected: 3.05s (debugger attached, not reporting)',
      );

      // Real flutter output should still pass through unfiltered.
      reader.processLogLine('flutter: hello world');

      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('hello world'));

      reader.dispose();
    });

    testWithoutContext('suppresses BackBoardServices snapshot-on-background errors', () async {
      final testLogger = BufferLogger.test();
      final reader = TvosPhysicalDeviceLogReader('test', logger: testLogger);
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      // Two snapshots — one when the app first goes to background, another
      // when the OS retries on a later transition. The hex pointers and the
      // surrounding NSError formatting vary between OS versions.
      reader.processLogLine(
        '2026-05-02 11:31:59.884006+0200 Runner[2956:1500908] [Common] '
        'Snapshot request 0x3001eed60 complete with error: '
        '<NSError: 0x3001df870; domain: BSActionErrorDomain; code: 1 ("response-not-possible")>',
      );
      reader.processLogLine(
        '2026-05-02 11:32:13.107011+0200 Runner[2956:1501032] [Common] '
        'Snapshot request 0x3001a1ef0 complete with error: '
        '<NSError: 0x3001ef900; domain: BSActionErrorDomain; code: 1 ("response-not-possible")>',
      );

      // Real flutter output should still pass through.
      reader.processLogLine('flutter: backgrounded');

      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('backgrounded'));

      reader.dispose();
    });

    testWithoutContext('does not swallow other BackBoardServices errors', () async {
      final testLogger = BufferLogger.test();
      final reader = TvosPhysicalDeviceLogReader('test', logger: testLogger);
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      // Only the specific `response-not-possible` snapshot failure is
      // benign. Other BSActionErrorDomain failures (different code or
      // different action class) are signal — pass them through.
      reader.processLogLine(
        '2026-05-02 11:31:59.884006+0200 Runner[2956:1500908] [Common] '
        'Snapshot request 0x3001eed60 complete with error: '
        '<NSError: 0x3001df870; domain: BSActionErrorDomain; code: 5 ("denied")>',
      );

      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('denied'));

      reader.dispose();
    });

    testWithoutContext('does not swallow non-debugger hang detections', () async {
      final testLogger = BufferLogger.test();
      final reader = TvosPhysicalDeviceLogReader('test', logger: testLogger);
      final lines = <String>[];
      reader.logLines.listen(lines.add);

      // Real hangs lack the "(debugger attached, not reporting)" suffix and
      // should still reach the user — that's a signal, not noise.
      reader.processLogLine(
        '2026-05-02 11:21:54.413893+0200 Runner[2936:1497883] [] '
        'Hang detected: 12.5s (always-reporting telemetry)',
      );

      await Future<void>.delayed(Duration.zero);

      expect(lines, hasLength(1));
      expect(lines.first, contains('Hang detected'));

      reader.dispose();
    });
  });

  group('TvosDevice physical properties', () {
    testWithoutContext('rejects disabling both VM service protections before building', () async {
      final device = TvosDevice(
        'physical-atv-id',
        name: 'Apple TV',
        logger: BufferLogger.test(),
        isSimulator: false,
      );

      await expectLater(
        device.startApp(
          null,
          debuggingOptions: DebuggingOptions.enabled(
            BuildInfo.debug,
            disableServiceAuthCodes: true,
            disableServiceOriginCheck: true,
          ),
        ),
        throwsToolExit(message: 'cannot be used together on a physical Apple TV'),
      );
    });

    testWithoutContext('physical device reports not emulator', () async {
      final device = TvosDevice(
        'physical-atv-id',
        name: 'Living Room Apple TV',
        logger: BufferLogger.test(),
        isSimulator: false,
      );

      expect(await device.isLocalEmulator, isFalse);
      expect(await device.emulatorId, isNull);
      expect(device.isSimulator, isFalse);
    });

    testWithoutContext('physical device supports all modes except jitRelease', () {
      final device = TvosDevice(
        'physical-atv-id',
        name: 'Apple TV',
        logger: BufferLogger.test(),
        isSimulator: false,
      );

      expect(device.supportsRuntimeMode(BuildMode.debug), isTrue);
      expect(device.supportsRuntimeMode(BuildMode.profile), isTrue);
      expect(device.supportsRuntimeMode(BuildMode.release), isTrue);
      expect(device.supportsRuntimeMode(BuildMode.jitRelease), isFalse);
    });

    testWithoutContext('getLogReader returns physical log reader for device', () async {
      final device = TvosDevice(
        'physical-id',
        name: 'Apple TV',
        logger: BufferLogger.test(),
        isSimulator: false,
      );

      final DeviceLogReader logReader = await device.getLogReader();
      expect(logReader, isA<TvosPhysicalDeviceLogReader>());
    });

    testWithoutContext('getLogReader returns simulator log reader for simulator', () async {
      final device = TvosDevice(
        'sim-id',
        name: 'Apple TV Simulator',
        logger: BufferLogger.test(),
        isSimulator: true,
      );

      final DeviceLogReader logReader = await device.getLogReader();
      expect(logReader, isA<TvosSimulatorLogReader>());
    });
  });

  group('TvosDevice.xcodeLaunchArguments', () {
    testWithoutContext('keep both VM Service protections and open it to the network', () {
      final List<String> arguments = TvosDevice.xcodeLaunchArguments(
        DebuggingOptions.enabled(BuildInfo.debug),
      );
      expect(arguments, isNot(contains('--disable-service-auth-codes')));
      expect(arguments, isNot(contains('--disable-service-origin-check')));
      for (final flag in <String>['--vm-service-host=0.0.0.0', '--enable-dart-profiling']) {
        expect(arguments.where((String argument) => argument == flag), hasLength(1));
      }
      // Only ios-deploy knows these.
      expect(arguments, isNot(contains('--enable-checked-mode')));
      expect(arguments, isNot(contains('--verify-entry-points')));
    });

    testWithoutContext('switch a protection off when that is asked for', () {
      expect(
        TvosDevice.xcodeLaunchArguments(
          DebuggingOptions.enabled(BuildInfo.debug, disableServiceAuthCodes: true),
        ),
        contains('--disable-service-auth-codes'),
      );
      expect(
        TvosDevice.xcodeLaunchArguments(
          DebuggingOptions.enabled(BuildInfo.debug, disableServiceOriginCheck: true),
        ),
        contains('--disable-service-origin-check'),
      );
    });
  });

  group('TvosDevice.vmServiceUriForTool', () {
    final Uri deviceUri = Uri.parse('http://192.168.1.50:53135/aBcD=/');
    late BufferLogger logger;
    late TvosDevice device;
    late TvosDevicePortForwarder forwarder;

    setUp(() {
      logger = BufferLogger.test();
      device = TvosDevice('physical-atv-id', name: 'Apple TV', logger: logger, isSimulator: false);
      forwarder = device.portForwarder as TvosDevicePortForwarder;
    });

    Future<Uri> uriFor({int? hostPort, bool disableServiceOriginCheck = false}) async {
      final Uri uri = await device.vmServiceUriForTool(
        deviceUri,
        DebuggingOptions.enabled(
          BuildInfo.debug,
          hostVmServicePort: hostPort,
          disableServiceOriginCheck: disableServiceOriginCheck,
        ),
      );
      return uri;
    }

    Future<bool> isOpen(int port) async {
      try {
        (await Socket.connect(InternetAddress.loopbackIPv4, port)).destroy();
        return true;
      } on SocketException {
        return false;
      }
    }

    tearDown(() => device.dispose());

    testWithoutContext('is a port on this Mac, with the token kept', () async {
      final Uri uri = await uriFor();
      expect(uri.host, '127.0.0.1');
      expect(uri.port, isNot(deviceUri.port));
      expect(uri.path, deviceUri.path);
      expect(await isOpen(uri.port), isTrue);
    });

    testWithoutContext('closes the port of the launch before', () async {
      final Uri first = await uriFor();
      final Uri second = await uriFor();
      expect(await isOpen(first.port), isFalse);
      expect(await isOpen(second.port), isTrue);
    });

    testWithoutContext('uses the port that is asked for, or says that it cannot', () async {
      final ServerSocket server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final int port = server.port;
      final Uri other = await uriFor(hostPort: port);
      expect(other.host, '127.0.0.1');
      expect(other.port, isNot(port));
      expect(logger.warningText, contains('Port $port on this Mac cannot be used'));

      await server.close();
      expect((await uriFor(hostPort: port)).port, port);
    });

    testWithoutContext('says so when the Apple TV does not answer', () async {
      void Function(Object error)? unreachable;
      forwarder.openRelay =
          ({
            required String deviceHost,
            required int devicePort,
            int hostPort = 0,
            void Function(Object error)? onUnreachable,
          }) {
            expect((deviceHost, devicePort), (deviceUri.host, deviceUri.port));
            unreachable = onUnreachable;
            return TvosVmServiceForward.start(deviceHost: deviceHost, devicePort: devicePort);
          };
      await uriFor();
      expect(logger.warningText, isEmpty);

      unreachable!(const SocketException('timed out'));
      expect(logger.warningText, contains('does not answer at 192.168.1.50:53135'));
      expect(logger.warningText, contains('Local Network permission'));
      // The token stays out of it.
      expect(logger.warningText, isNot(contains('aBcD')));
    });

    testWithoutContext('says what a refused connection means', () async {
      void Function(Object error)? unreachable;
      forwarder.openRelay =
          ({
            required String deviceHost,
            required int devicePort,
            int hostPort = 0,
            void Function(Object error)? onUnreachable,
          }) {
            unreachable = onUnreachable;
            return TvosVmServiceForward.start(deviceHost: deviceHost, devicePort: devicePort);
          };
      await uriFor();
      unreachable!(
        const SocketException('Connection refused', osError: OSError('Connection refused', 61)),
      );
      expect(logger.warningText, contains('--vm-service-host=0.0.0.0'));
      // The Apple TV did answer, so its network is not what is wrong.
      expect(logger.warningText, isNot(contains('Local Network permission')));
    });

    testWithoutContext(
      'is the address on the network, and shown, without the origin check',
      () async {
        forwarder.openRelay =
            ({
              required String deviceHost,
              required int devicePort,
              int hostPort = 0,
              void Function(Object error)? onUnreachable,
            }) => fail('nothing to relay: the service accepts its own address then');
        expect(await uriFor(disableServiceOriginCheck: true), deviceUri);
        expect(logger.statusText, contains('$deviceUri'));
      },
    );

    testWithoutContext('falls back to the address on the network when no port opens', () async {
      forwarder.openRelay =
          ({
            required String deviceHost,
            required int devicePort,
            int hostPort = 0,
            void Function(Object error)? onUnreachable,
          }) => Future<TvosVmServiceForward>.error(const SocketException('no sockets left'));
      expect(await uriFor(), deviceUri);
      expect(logger.warningText, contains('no sockets left'));
    });
  });

  group('TvosDevice.portForwarder', () {
    testWithoutContext('has nothing to do for a simulator', () async {
      final device = TvosDevice(
        'sim-uuid',
        name: 'Apple TV',
        logger: BufferLogger.test(),
        isSimulator: true,
      );
      expect(device.portForwarder, isA<NoOpDevicePortForwarder>());
      await device.dispose();
    });

    testWithoutContext('closes its ports with the device', () async {
      final device = TvosDevice(
        'physical-atv-id',
        name: 'Apple TV',
        logger: BufferLogger.test(),
        isSimulator: false,
      );
      await device.relayVmService(Uri.parse('http://192.168.1.50:53135/aBcD=/'));
      expect(device.portForwarder.forwardedPorts, hasLength(1));
      await device.dispose();
      expect(device.portForwarder.forwardedPorts, isEmpty);
    });
  });

  group('TvosDevice.getVMServiceDiscoveryForAttach', () {
    late BufferLogger logger;
    late _FakeMDns mdns;

    setUp(() {
      logger = BufferLogger.test();
      mdns = _FakeMDns();
    });

    TvosDevice deviceWith({required bool isSimulator}) =>
        TvosDevice('atv-id', name: 'Apple TV', logger: logger, isSimulator: isSimulator);

    testUsingContext('finds the app on an Apple TV and leads to it through this Mac', () async {
      final TvosDevice device = deviceWith(isSimulator: false);
      addTearDown(device.dispose);
      final Uri uri = await device
          .getVMServiceDiscoveryForAttach(
            appId: 'com.example.app',
            filterDevicePort: 53135,
            ipv6: false,
            logger: logger,
          )
          .firstValidUri();

      expect(mdns.asked, (
        applicationId: 'com.example.app',
        deviceVmservicePort: 53135,
        useDeviceIPAsHost: true,
      ));
      expect(uri.host, '127.0.0.1');
      expect(uri.path, '/aBcD=/');
      final ForwardedPort forwarded = device.portForwarder.forwardedPorts.single;
      expect((forwarded.hostPort, forwarded.devicePort), (uri.port, 53135));
    }, overrides: <Type, Generator>{MDnsVmServiceDiscovery: () => mdns});

    testUsingContext('uses the port on this Mac that is asked for', () async {
      final ServerSocket free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final int port = free.port;
      await free.close();

      final TvosDevice device = deviceWith(isSimulator: false);
      addTearDown(device.dispose);
      final Uri uri = await device
          .getVMServiceDiscoveryForAttach(expectedHostPort: port, ipv6: false, logger: logger)
          .firstValidUri();
      expect(uri.port, port);
    }, overrides: <Type, Generator>{MDnsVmServiceDiscovery: () => mdns});

    testUsingContext('reads the log of a simulator, as before', () {
      expect(
        deviceWith(isSimulator: true).getVMServiceDiscoveryForAttach(ipv6: false, logger: logger),
        isA<LogScanningVMServiceDiscoveryForAttach>(),
      );
    }, overrides: <Type, Generator>{MDnsVmServiceDiscovery: () => mdns});
  });

  group('the command that prepares debugger support', () {
    for (final installed in <({Version xcode, bool named})>[
      (xcode: Version(27, 1, 0), named: true),
      (xcode: Version(16, 2, 0), named: false),
    ]) {
      testUsingContext(
        'with Xcode ${installed.xcode} is ${installed.named ? 'for this Apple TV' : 'left out'}',
        () {
          final device = TvosDevice(
            'the-device-id',
            name: 'Bedroom',
            logger: BufferLogger.test(),
            isSimulator: false,
          );
          expect(
            device.deviceSupport.missingSymbolsWarning(),
            installed.named
                ? contains('-prepareDeviceSupport -destination "id=the-device-id"')
                : isNot(contains('-prepareDeviceSupport')),
          );
        },
        overrides: <Type, Generator>{
          FileSystem: () => MemoryFileSystem.test(),
          ProcessManager: FakeProcessManager.any,
          Xcode: () => Xcode.test(
            processManager: FakeProcessManager.any(),
            xcodeProjectInterpreter: XcodeProjectInterpreter.test(
              processManager: FakeProcessManager.any(),
              version: installed.xcode,
            ),
          ),
        },
      );
    }
  });

  group('TvosDevice.parseDeviceUdid', () {
    // The Xcode-debugger fallback (used when lldb can't attach over a wireless
    // tunnel) identifies the device by its hardware UDID, which we read from
    // `devicectl device info details --json-output`. The CoreDevice identifier
    // `devicectl` otherwise uses is a GUID Xcode does not recognise.
    testWithoutContext('extracts the hardware UDID from devicectl info details JSON', () {
      const jsonOutput = '''
{
  "result": {
    "hardwareProperties": {
      "udid": "00008110-00114D2E36F0A01E",
      "platform": "tvOS",
      "marketingName": "Apple TV 4K (3rd generation)"
    }
  },
  "info": { "outcome": "success" }
}
''';
      expect(TvosDevice.parseDeviceUdid(jsonOutput), '00008110-00114D2E36F0A01E');
    });

    testWithoutContext('returns null when the UDID is missing', () {
      expect(TvosDevice.parseDeviceUdid('{"result": {"hardwareProperties": {}}}'), isNull);
      expect(TvosDevice.parseDeviceUdid('{"result": {}}'), isNull);
      expect(TvosDevice.parseDeviceUdid('{}'), isNull);
    });

    testWithoutContext('returns null for malformed or empty JSON', () {
      expect(TvosDevice.parseDeviceUdid('not json'), isNull);
      expect(TvosDevice.parseDeviceUdid(''), isNull);
    });
  });
}

/// Finds one app, on an Apple TV at 192.168.1.50.
class _FakeMDns extends Fake implements MDnsVmServiceDiscovery {
  ({String? applicationId, int? deviceVmservicePort, bool useDeviceIPAsHost})? asked;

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
    asked = (
      applicationId: applicationId,
      deviceVmservicePort: deviceVmservicePort,
      useDeviceIPAsHost: useDeviceIPAsHost,
    );
    return Uri.parse('http://192.168.1.50:53135/aBcD=/');
  }
}

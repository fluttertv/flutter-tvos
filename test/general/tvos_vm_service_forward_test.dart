// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/device_port_forwarder.dart';
import 'package:flutter_tvos/tvos_vm_service_forward.dart';

import '../src/common.dart';

void main() {
  final String loopback = InternetAddress.loopbackIPv4.address;

  group('a request', () {
    late HttpServer device;
    late TvosVmServiceForward forward;
    final hosts = <String?>[];

    setUp(() async {
      hosts.clear();
      // Stands in for the VM Service: records the Host it is asked for.
      device = await HttpServer.bind(loopback, 0);
      device.listen((HttpRequest request) {
        hosts.add(request.headers.value('Host'));
        request.response
          ..write('ok ${request.uri.path}')
          ..close();
      });
      forward = await TvosVmServiceForward.start(deviceHost: loopback, devicePort: device.port);
    });

    tearDown(() async {
      await forward.close();
      await device.close(force: true);
    });

    test('has only host and port rewritten', () {
      final Uri local = forward.rewrite(Uri.parse('http://192.168.1.50:53135/aBcD=/'));
      expect(local.host, '127.0.0.1');
      expect(local.port, forward.port);
      expect(local.port, isNot(device.port));
      expect(local.path, '/aBcD=/');
      expect(local.scheme, 'http');
    });

    test('is relayed and arrives with a loopback Host', () async {
      final client = HttpClient();
      final HttpClientRequest request = await client.getUrl(
        forward.rewrite(Uri.parse('http://192.168.1.50:1/token/getVersion')),
      );
      final HttpClientResponse response = await request.close();
      expect(await utf8.decodeStream(response), 'ok /token/getVersion');
      expect(hosts, <String>['127.0.0.1:${forward.port}']);
      client.close(force: true);
    });

    test('is refused once the relay is closed', () async {
      final int port = forward.port;
      await forward.close();
      await expectLater(Socket.connect(loopback, port), throwsA(isA<SocketException>()));
    });
  });

  /// Completes once [socket] has nothing more to read, closed or reset.
  Future<void> ended(Socket socket) async {
    try {
      await socket.drain<void>().timeout(const Duration(seconds: 10));
    } on SocketException {
      // Reset.
    }
  }

  /// A device that does [onClient] with every connection, behind a relay.
  Future<TvosVmServiceForward> relayTo(void Function(Socket client) onClient) async {
    final ServerSocket device = await ServerSocket.bind(loopback, 0);
    addTearDown(device.close);
    device.listen(onClient);
    final TvosVmServiceForward forward = await TvosVmServiceForward.start(
      deviceHost: loopback,
      devicePort: device.port,
    );
    addTearDown(forward.close);
    return forward;
  }

  Future<Socket> connectTo(TvosVmServiceForward forward) async {
    final Socket client = await Socket.connect(loopback, forward.port);
    addTearDown(client.destroy);
    return client;
  }

  group('the bytes', () {
    test('of a large answer all arrive, however slowly they are read', () async {
      const int size = 32 << 20;
      final TvosVmServiceForward forward = await relayTo((Socket device) async {
        device.add(Uint8List(size));
        await device.flush();
        await device.close();
      });

      final Socket client = await connectTo(forward);
      var received = 0;
      var sincePause = 0;
      await for (final Uint8List chunk in client) {
        received += chunk.length;
        sincePause += chunk.length;
        if (sincePause >= 1 << 20) {
          sincePause = 0;
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      }
      expect(received, size);
    });

    test('of an answer still arrive after the request side has closed', () async {
      final TvosVmServiceForward forward = await relayTo((Socket device) {
        device.listen(
          (_) {},
          onDone: () {
            device
              ..write('pong')
              ..close();
          },
        );
      });

      final Socket client = await connectTo(forward);
      final Future<String> answer = utf8.decoder.bind(client).join();
      client.write('ping');
      unawaited(client.close());
      expect(await answer.timeout(const Duration(seconds: 10)), 'pong');
    });

    test('are not collected here when nobody reads them', () async {
      const int chunk = 1 << 20;
      const chunks = 256;
      var sent = 0;
      final TvosVmServiceForward forward = await relayTo((Socket device) async {
        try {
          while (sent < chunks) {
            device.add(Uint8List(chunk));
            await device.flush();
            sent++;
          }
        } on SocketException {
          // The test is over.
        }
      });

      final Socket client = await connectTo(forward);
      client.listen((_) {}, onError: (Object _) {}).pause();

      // The device is done, or stands still, once the count stops moving.
      int before;
      do {
        before = sent;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      } while (sent != before && sent < chunks);
      expect(sent, lessThan(chunks ~/ 4), reason: 'the relay took ${sent}MiB off the device');
    });
  });

  group('a side that goes away', () {
    // Unread data makes the operating system answer with a reset rather than an
    // orderly end, which is what closing a DevTools tab mid-transfer does.
    Future<List<Object>> errorsAfter(
      Future<void> Function(TvosVmServiceForward forward) body, {
      required void Function(Socket client) device,
    }) async {
      final errors = <Object>[];
      final done = Completer<void>();
      await runZonedGuarded(() async {
        await body(await relayTo(device));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        done.complete();
      }, (Object error, StackTrace _) => errors.add(error));
      await done.future;
      return errors;
    }

    test('at the device leaves no error behind and ends the client', () async {
      late Socket client;
      final List<Object> errors = await errorsAfter(
        (TvosVmServiceForward forward) async {
          client = await connectTo(forward);
          client.done.ignore();
          client.add(Uint8List(32 << 20));
          await ended(client);
        },
        device: (Socket device) {
          device.listen((_) {}).pause();
          Timer(const Duration(milliseconds: 200), device.destroy);
        },
      );
      expect(errors, isEmpty);
    });

    test('at the client leaves no error behind and ends the device', () async {
      final deviceEnded = Completer<void>();
      final List<Object> errors = await errorsAfter(
        (TvosVmServiceForward forward) async {
          final Socket client = await connectTo(forward);
          client.listen((_) {}, onError: (Object _) {}).pause();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          client.destroy();
          await deviceEnded.future.timeout(const Duration(seconds: 10));
        },
        device: (Socket device) {
          device.done.ignore();
          device.add(Uint8List(32 << 20));
          deviceEnded.complete(ended(device));
        },
      );
      expect(errors, isEmpty);
    });
  });

  group('a device that cannot be reached', () {
    /// A port nothing listens on.
    Future<int> closedPort() async {
      final ServerSocket server = await ServerSocket.bind(loopback, 0);
      final int port = server.port;
      await server.close();
      return port;
    }

    test('is reported once, and every client is let go', () async {
      final reports = <Object>[];
      final TvosVmServiceForward forward = await TvosVmServiceForward.start(
        deviceHost: loopback,
        devicePort: await closedPort(),
        onUnreachable: reports.add,
      );
      addTearDown(forward.close);

      for (var attempt = 0; attempt < 3; attempt++) {
        final Socket client = await connectTo(forward);
        await ended(client);
      }
      expect(reports, hasLength(1));
      expect(reports.single, isA<SocketException>());
    });

    /// A device that says hello to every connection.
    Future<ServerSocket> greeter() async {
      final ServerSocket device = await ServerSocket.bind(loopback, 0);
      addTearDown(device.close);
      device.listen(
        (Socket client) => client
          ..write('hello')
          ..close(),
      );
      return device;
    }

    test('is reported while it is still tried, and used when it answers after all', () async {
      final ServerSocket device = await greeter();
      final report = Completer<Object>();
      final TvosVmServiceForward forward = await TvosVmServiceForward.start(
        deviceHost: loopback,
        devicePort: device.port,
        onUnreachable: report.complete,
      );
      addTearDown(forward.close);
      // A network on which the operating system has to try again and again.
      final connection = Completer<Socket>();
      forward
        ..patience = const Duration(milliseconds: 50)
        ..connect = (String host, int port) => connection.future;

      final Socket client = await connectTo(forward);
      final Future<String> answer = utf8.decoder.bind(client).join();
      expect(
        await report.future.timeout(const Duration(seconds: 10)),
        contains('no connection within'),
      );

      connection.complete(Socket.connect(loopback, device.port));
      expect(await answer.timeout(const Duration(seconds: 10)), 'hello');
    });

    test('is not reported for one connection when it has taken another', () async {
      final ServerSocket device = await greeter();
      final reports = <Object>[];
      final TvosVmServiceForward forward = await TvosVmServiceForward.start(
        deviceHost: loopback,
        devicePort: device.port,
        onUnreachable: reports.add,
      );
      addTearDown(forward.close);
      forward.patience = const Duration(milliseconds: 200);

      // The first one hangs, the second gets through, the third is refused.
      final hangs = Completer<Socket>();
      final outcomes = <Future<Socket> Function()>[
        () => hangs.future,
        () => Socket.connect(loopback, device.port),
        () async => throw const SocketException('timed out'),
      ];
      var next = 0;
      forward.connect = (String host, int port) => outcomes[next++]();

      final Socket first = await connectTo(forward);
      await ended(await connectTo(forward));
      await ended(await connectTo(forward));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(next, 3);
      expect(reports, isEmpty);

      hangs.completeError(const SocketException('timed out'));
      await ended(first);
      expect(reports, isEmpty);
    });
  });

  group('a relay that is closed while the device is being connected to', () {
    late Completer<void> connecting;
    late Completer<Socket> connection;
    late TvosVmServiceForward forward;
    final reports = <Object>[];

    setUp(() async {
      connecting = Completer<void>();
      connection = Completer<Socket>();
      reports.clear();
      forward = await TvosVmServiceForward.start(
        deviceHost: loopback,
        devicePort: 9,
        onUnreachable: reports.add,
      );
      forward.connect = (String host, int port) {
        connecting.complete();
        return connection.future;
      };
    });

    test('keeps neither side', () async {
      final ServerSocket device = await ServerSocket.bind(loopback, 0);
      addTearDown(device.close);
      final Future<Socket> onDevice = device.first;

      final Socket client = await connectTo(forward);
      await connecting.future;
      await forward.close();
      connection.complete(Socket.connect(loopback, device.port));

      await ended(client);
      await ended(await onDevice);
    });

    test('does not report the device', () async {
      final Socket client = await connectTo(forward);
      await connecting.future;
      await forward.close();
      connection.completeError(const SocketException('timed out'));
      await ended(client);
      expect(reports, isEmpty);
    });
  });

  test('listens on the port that is asked for', () async {
    final ServerSocket free = await ServerSocket.bind(loopback, 0);
    final int port = free.port;
    await free.close();

    final TvosVmServiceForward forward = await TvosVmServiceForward.start(
      deviceHost: loopback,
      devicePort: 9,
      hostPort: port,
    );
    addTearDown(forward.close);
    expect(forward.port, port);
  });

  group('TvosDevicePortForwarder', () {
    late BufferLogger logger;
    late TvosDevicePortForwarder forwarder;

    setUp(() {
      logger = BufferLogger.test();
      forwarder = TvosDevicePortForwarder(logger);
      addTearDown(forwarder.dispose);
    });

    /// What a server on "the Apple TV" that greets with [greeting] is asked by.
    Future<ServerSocket> serve(String greeting) async {
      final ServerSocket device = await ServerSocket.bind(loopback, 0);
      addTearDown(device.close);
      device.listen(
        (Socket client) => client
          ..write(greeting)
          ..close(),
      );
      return device;
    }

    Future<String> greetingAt(int port) async {
      final Socket client = await Socket.connect(loopback, port);
      return utf8.decodeStream(client);
    }

    Future<bool> isOpen(int port) async {
      try {
        (await Socket.connect(loopback, port)).destroy();
        return true;
      } on SocketException {
        return false;
      }
    }

    test('needs to have been told where the Apple TV is', () async {
      expect(forwarder.forwardedPorts, isEmpty);
      await expectLater(
        forwarder.forward(1234),
        throwsToolExit(message: 'the address of the Apple TV is only known once'),
      );
    });

    test('forwards any port of the Apple TV once it knows', () async {
      final ServerSocket service = await serve('service');
      final ServerSocket other = await serve('other');

      final Uri local = await forwarder.forwardUri(
        Uri.parse('http://$loopback:${service.port}/aBcD=/'),
      );
      expect(local.path, '/aBcD=/');
      expect(await greetingAt(local.port), 'service');

      final int port = await forwarder.forward(other.port);
      expect(await greetingAt(port), 'other');

      expect(
        <(int, int)>[
          for (final ForwardedPort forwarded in forwarder.forwardedPorts)
            (forwarded.hostPort, forwarded.devicePort),
        ],
        <(int, int)>[(local.port, service.port), (port, other.port)],
      );
    });

    test('stops one port, or all', () async {
      final ServerSocket service = await serve('service');
      final Uri first = await forwarder.forwardUri(Uri.parse('http://$loopback:${service.port}/'));
      final int second = await forwarder.forward(service.port);
      final int third = await forwarder.forward(service.port);

      await forwarder.unforward(ForwardedPort(second, service.port));
      expect(await isOpen(second), isFalse);
      expect(await isOpen(first.port), isTrue);
      expect(forwarder.forwardedPorts, hasLength(2));
      // Not one of its own.
      await forwarder.unforward(ForwardedPort(second, service.port));
      expect(forwarder.forwardedPorts, hasLength(2));

      await forwarder.dispose();
      expect(await isOpen(first.port), isFalse);
      expect(await isOpen(third), isFalse);
      expect(forwarder.forwardedPorts, isEmpty);
    });

    test('takes another port when the one that is asked for is in use', () async {
      final ServerSocket service = await serve('service');
      final ServerSocket taken = await serve('taken');
      await forwarder.forwardUri(Uri.parse('http://$loopback:${service.port}/'));

      final int port = await forwarder.forward(service.port, hostPort: taken.port);
      expect(port, isNot(taken.port));
      expect(await greetingAt(port), 'service');
      expect(logger.warningText, contains('Port ${taken.port} on this Mac cannot be used'));
    });

    test('names the address that does not answer', () async {
      final ServerSocket gone = await ServerSocket.bind(loopback, 0);
      final int port = gone.port;
      await gone.close();

      final Uri local = await forwarder.forwardUri(Uri.parse('http://$loopback:$port/aBcD=/'));
      final Socket client = await Socket.connect(loopback, local.port);
      await ended(client);
      expect(logger.warningText, contains('does not answer at $loopback:$port'));
      // A real refusal, as macOS words it.
      expect(logger.warningText, contains('Nothing listens there'));
      expect(logger.warningText, isNot(contains('aBcD')));
    });
  });
}

// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_tvos/tvos_vm_service_forward.dart';

import '../src/common.dart';

void main() {
  late HttpServer device;
  late TvosVmServiceForward forward;
  final hosts = <String?>[];

  setUp(() async {
    hosts.clear();
    // Stands in for the VM Service: records the Host it is asked for.
    device = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    device.listen((HttpRequest request) {
      hosts.add(request.headers.value('Host'));
      request.response
        ..write('ok ${request.uri.path}')
        ..close();
    });
    forward = await TvosVmServiceForward.start(
      deviceHost: InternetAddress.loopbackIPv4.address,
      devicePort: device.port,
    );
  });

  tearDown(() async {
    await forward.close();
    await device.close(force: true);
  });

  test('rewrites only host and port', () {
    final Uri local = forward.rewrite(Uri.parse('http://192.168.0.19:53135/aBcD=/'));
    expect(local.host, '127.0.0.1');
    expect(local.port, forward.port);
    expect(local.port, isNot(device.port));
    expect(local.path, '/aBcD=/');
    expect(local.scheme, 'http');
  });

  test('relays a request, which arrives with a loopback Host', () async {
    final client = HttpClient();
    final HttpClientRequest request = await client.getUrl(
      forward.rewrite(Uri.parse('http://192.168.0.19:1/token/getVersion')),
    );
    final HttpClientResponse response = await request.close();
    expect(await utf8.decodeStream(response), 'ok /token/getVersion');
    expect(hosts, <String>['127.0.0.1:${forward.port}']);
    client.close(force: true);
  });

  test('refuses connections once closed', () async {
    final int port = forward.port;
    await forward.close();
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, port),
      throwsA(isA<SocketException>()),
    );
  });
}

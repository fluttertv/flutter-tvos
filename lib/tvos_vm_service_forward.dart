// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';

/// Relays a loopback port on this Mac to the Dart VM Service on an Apple TV.
///
/// The VM Service answers 403 "forbidden origin" to any request whose `Host`
/// header is not `localhost`, `127.0.0.1`, `::1` or the address it bound to.
/// On a device it binds to `0.0.0.0` and is reached at the Apple TV's LAN
/// address, which is none of those, so the tool cannot connect to it directly.
/// A connection made to `127.0.0.1:<port>` carries a `Host` the service
/// accepts, and both of its checks, `Host` and `Origin`, stay on. The
/// alternative, `--disable-service-origin-check`, turns both off and would let
/// a web page open in any browser on the network drive a debug build.
///
/// An Apple TV has no USB data port, so there is no device-side forwarder to
/// use, as there is for a cabled iPhone.
class TvosVmServiceForward {
  TvosVmServiceForward._(this._server, this.deviceHost, this.devicePort);

  final ServerSocket _server;
  final String deviceHost;
  final int devicePort;
  final Set<Socket> _sockets = <Socket>{};

  /// The loopback port to connect to.
  int get port => _server.port;

  /// [deviceUri] with the loopback address and [port] in place of the
  /// device's; scheme, path and query are kept.
  Uri rewrite(Uri deviceUri) =>
      deviceUri.replace(host: InternetAddress.loopbackIPv4.address, port: port);

  static Future<TvosVmServiceForward> start({
    required String deviceHost,
    required int devicePort,
  }) async {
    final ServerSocket server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final forward = TvosVmServiceForward._(server, deviceHost, devicePort);
    server.listen(forward._relay, onError: (Object _) {});
    return forward;
  }

  Future<void> _relay(Socket local) async {
    final Socket remote;
    try {
      remote = await Socket.connect(deviceHost, devicePort);
    } on Object {
      local.destroy();
      return;
    }
    _sockets
      ..add(local)
      ..add(remote);
    void closeBoth() {
      _sockets
        ..remove(local)
        ..remove(remote);
      local.destroy();
      remote.destroy();
    }

    local.listen(remote.add, onDone: closeBoth, onError: (Object _) => closeBoth());
    remote.listen(local.add, onDone: closeBoth, onError: (Object _) => closeBoth());
  }

  Future<void> close() async {
    await _server.close();
    for (final Socket socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();
  }
}

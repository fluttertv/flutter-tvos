// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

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
/// Those checks stop a browser, not a program that writes its own `Host`. What
/// keeps other programs on the network out is the token in the service's path,
/// which [rewrite] leaves as it is.
///
/// An Apple TV has no USB data port, so there is no device-side forwarder to
/// use, as there is for a cabled iPhone.
class TvosVmServiceForward {
  TvosVmServiceForward._(this._server, this.deviceHost, this.devicePort, this._onUnreachable);

  final ServerSocket _server;
  final String deviceHost;
  final int devicePort;
  final void Function(Object error)? _onUnreachable;
  final Set<Socket> _sockets = <Socket>{};
  bool _closed = false;
  bool _reached = false;
  bool _reported = false;

  /// The loopback port to connect to.
  int get port => _server.port;

  /// [deviceUri] with the loopback address and [port] in place of the
  /// device's; scheme, path and query are kept.
  Uri rewrite(Uri deviceUri) =>
      deviceUri.replace(host: InternetAddress.loopbackIPv4.address, port: port);

  /// Listens on [hostPort], or on any free port when it is 0.
  ///
  /// [onUnreachable] is called once, while the device has not taken a connection
  /// yet: after [patience], or as soon as an attempt fails. A client only sees a
  /// connection to this Mac that is silent and then reset, and `flutter_tools`
  /// tries again without end and without naming the device. Once the device has
  /// taken a connection, a later one that fails is not reported: the tool itself
  /// notices when it loses the app.
  static Future<TvosVmServiceForward> start({
    required String deviceHost,
    required int devicePort,
    int hostPort = 0,
    void Function(Object error)? onUnreachable,
  }) async {
    final ServerSocket server = await ServerSocket.bind(InternetAddress.loopbackIPv4, hostPort);
    final forward = TvosVmServiceForward._(server, deviceHost, devicePort, onUnreachable);
    server.listen(
      forward._relay,
      // The listening socket itself failed, for example because the process ran
      // out of file descriptors. To whoever connects next that is the same as a
      // device that does not answer.
      onError: forward._report,
    );
    return forward;
  }

  /// How the device is connected to. Replaced in tests.
  @visibleForTesting
  Future<Socket> Function(String host, int port) connect = Socket.connect;

  /// How long the device may leave a connection unanswered before that is
  /// reported.
  ///
  /// The attempt goes on after that, for as long as the operating system allows.
  /// On a home network a connection to an Apple TV that works can need several
  /// tries: of 48 that were measured, 12 took a second or more and the slowest
  /// took seven. Giving up on those would end sessions that only need patience.
  @visibleForTesting
  Duration patience = const Duration(seconds: 10);

  void _report(Object error) {
    if (_closed || _reported) {
      return;
    }
    _reported = true;
    _onUnreachable?.call(error);
  }

  void _reportNotReached(Object error) {
    if (!_reached) {
      _report(error);
    }
  }

  Future<void> _relay(Socket local) async {
    final notice = Timer(
      patience,
      () => _reportNotReached('no connection within ${patience.inSeconds} seconds'),
    );
    final Socket remote;
    try {
      remote = await connect(deviceHost, devicePort);
    } on Object catch (error) {
      local.destroy();
      _reportNotReached(error);
      return;
    } finally {
      notice.cancel();
    }
    _reached = true;
    if (_closed) {
      // Closed while the device was being connected to: nothing would ever end
      // this pair.
      local.destroy();
      remote.destroy();
      return;
    }
    _sockets
      ..add(local)
      ..add(remote);
    try {
      await Future.wait(<Future<void>>[
        _pipe(local, remote),
        _pipe(remote, local),
      ], eagerError: true);
    } on Object {
      // One side went away in the middle of a transfer. The other learns of it
      // below, as it would without a relay in between.
    } finally {
      _sockets
        ..remove(local)
        ..remove(remote);
      local.destroy();
      remote.destroy();
    }
  }

  /// Passes on what [from] sends until it is done sending, then says so to
  /// [to]. The other direction stays open: an answer may still be on its way.
  ///
  /// [Socket.addStream] reads [from] only as fast as [to] takes the bytes, and
  /// a write that fails ends up in the returned future. [Socket.add] does
  /// neither: it queues without limit, and reports a failed write to
  /// [Socket.done], where an error nobody awaits ends the tool.
  static Future<void> _pipe(Socket from, Socket to) async {
    await to.addStream(from);
    await to.close();
  }

  Future<void> close() async {
    _closed = true;
    await _server.close();
    for (final Socket socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();
  }
}

// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:flutter_tools/src/base/common.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/device_port_forwarder.dart';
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
/// Those checks stop a browser, not a program that writes its own `Host`. That
/// one needs the token in the service's path, which [rewrite] leaves as it is.
/// The app announces it over Bonjour, so whoever looks for it there has it.
///
/// An Apple TV has no USB data port, so there is no device-side forwarder to
/// use, as there is for a cabled iPhone. [TvosDevicePortForwarder] opens these
/// for `flutter_tools`.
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

/// Forwards ports of this Mac to an Apple TV, each with a [TvosVmServiceForward].
///
/// `flutter_tools` asks a device for a forwarded port by the device's port
/// alone, which is all a cabled iPhone needs. An Apple TV is on the network, so
/// its address has to be known as well. It comes with the first [forwardUri],
/// from whatever found the app: `run`, `attach`, or the address given to
/// `attach --debug-url`.
class TvosDevicePortForwarder implements DevicePortForwarder {
  TvosDevicePortForwarder(this._logger);

  final Logger _logger;
  final List<TvosVmServiceForward> _relays = <TvosVmServiceForward>[];
  String? _deviceHost;

  /// How a relay is opened. Replaced in tests.
  @visibleForTesting
  Future<TvosVmServiceForward> Function({
    required String deviceHost,
    required int devicePort,
    int hostPort,
    void Function(Object error)? onUnreachable,
  })
  openRelay = TvosVmServiceForward.start;

  @override
  List<ForwardedPort> get forwardedPorts => <ForwardedPort>[
    for (final TvosVmServiceForward relay in _relays) ForwardedPort(relay.port, relay.devicePort),
  ];

  /// Forwards to [deviceUri], an address of the Apple TV, and returns the
  /// address on this Mac that leads there. [hostPort] is as for [forward].
  Future<Uri> forwardUri(Uri deviceUri, {int? hostPort}) async {
    _deviceHost = deviceUri.host;
    final TvosVmServiceForward relay = await _relay(deviceUri.host, deviceUri.port, hostPort);
    return relay.rewrite(deviceUri);
  }

  /// Forwards [hostPort] to [devicePort], or another port of this Mac when that
  /// one is taken. The returned port is the one in use.
  @override
  Future<int> forward(int devicePort, {int? hostPort}) async {
    final String? deviceHost = _deviceHost;
    if (deviceHost == null) {
      throwToolExit(
        'Cannot forward port $devicePort: the address of the Apple TV is only known once '
        'an app on it was started or attached to.',
      );
    }
    return (await _relay(deviceHost, devicePort, hostPort)).port;
  }

  Future<TvosVmServiceForward> _relay(String deviceHost, int devicePort, int? hostPort) async {
    final String address = Uri(host: deviceHost, port: devicePort).authority;
    Future<TvosVmServiceForward> relayOn(int port) => openRelay(
      deviceHost: deviceHost,
      devicePort: devicePort,
      hostPort: port,
      onUnreachable: (Object error) => _logger.printWarning(
        'The app on the Apple TV does not answer at $address: $error\n'
        'Still trying. ${_isRefusal(error) ? _refusalHint : _silenceHint}',
      ),
    );

    TvosVmServiceForward relay;
    try {
      relay = await relayOn(hostPort ?? 0);
    } on SocketException catch (e) {
      if (hostPort == null || hostPort == 0) {
        rethrow;
      }
      _logger.printWarning('Port $hostPort on this Mac cannot be used, taking another one: $e');
      relay = await relayOn(0);
    }
    _relays.add(relay);
    return relay;
  }

  static const _silenceHint =
      'Check that the Apple TV is awake and on the same network as this Mac, and '
      'that your terminal has Local Network permission (System Settings ▸ Privacy '
      '& Security ▸ Local Network).';

  /// The Apple TV is there, so what [_silenceHint] says would lead nowhere.
  static const _refusalHint =
      'Nothing listens there: the app has ended, or it was started without '
      '`flutter-tvos run` and only listens on the Apple TV itself. In that case '
      'start it with --vm-service-host=0.0.0.0.';

  static bool _isRefusal(Object error) =>
      error is SocketException && error.osError?.errorCode == _econnrefused;

  /// `ECONNREFUSED` on macOS.
  static const _econnrefused = 61;

  @override
  Future<void> unforward(ForwardedPort forwardedPort) async {
    final int index = _relays.indexWhere(
      (TvosVmServiceForward relay) => relay.port == forwardedPort.hostPort,
    );
    if (index != -1) {
      await _relays.removeAt(index).close();
    }
  }

  @override
  Future<void> dispose() async {
    final List<TvosVmServiceForward> relays = _relays.toList();
    _relays.clear();
    for (final relay in relays) {
      await relay.close();
    }
  }
}

// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddress, Process;

import 'package:file/file.dart';
import 'package:flutter_tools/src/application_package.dart';
import 'package:flutter_tools/src/base/common.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/base/process.dart';
import 'package:flutter_tools/src/base/version.dart';
import 'package:flutter_tools/src/build_info.dart';
import 'package:flutter_tools/src/device.dart';
import 'package:flutter_tools/src/device_port_forwarder.dart';
import 'package:flutter_tools/src/device_vm_service_discovery_for_attach.dart';
import 'package:flutter_tools/src/globals.dart' as globals;
import 'package:flutter_tools/src/ios/lldb.dart';
import 'package:flutter_tools/src/ios/xcode_debug.dart';
import 'package:flutter_tools/src/ios/xcodeproj.dart';
import 'package:flutter_tools/src/macos/xcode.dart';
import 'package:flutter_tools/src/mdns_discovery.dart';
import 'package:flutter_tools/src/project.dart';
import 'package:flutter_tools/src/protocol_discovery.dart';
import 'package:flutter_tools/src/vmservice.dart';
import 'package:meta/meta.dart';

import 'tvos_application_package.dart';
import 'tvos_build_info.dart';
import 'tvos_builder.dart';
import 'tvos_device_support.dart';
import 'tvos_vm_service_forward.dart';

/// A log reader that captures logs from a physical tvOS device via devicectl.
///
/// Uses `xcrun devicectl device process launch --console` output or
/// `log stream` via devicectl to capture the VM service URL.
class TvosPhysicalDeviceLogReader implements DeviceLogReader {
  /// Creates a log reader for a physical tvOS device.
  ///
  /// [logger] is used for noise-filtered lines (demoted to printTrace). If
  /// omitted, falls back to the DI-injected [globals.logger] — safe for
  /// production use. Pass an explicit logger in unit tests to avoid needing
  /// a full Zone context.
  TvosPhysicalDeviceLogReader(this.name, {Logger? logger}) : _logger = logger;

  /// Logger for noise-filtered lines. Lazily resolved from globals so that
  /// production code doesn't need to pass it, but tests can inject explicitly.
  final Logger? _logger;
  Logger get _log => _logger ?? globals.logger;

  final StreamController<String> _linesController = StreamController<String>.broadcast();

  Process? _logProcess;

  @override
  final String name;

  @override
  Stream<String> get logLines => _linesController.stream;

  /// Starts streaming logs from the physical device using `log stream` via devicectl.
  Future<void> startLogStream(String deviceId) async {
    _logProcess = await globals.processManager.start(<String>[
      'xcrun', 'devicectl', 'device', 'process', 'launch',
      '--terminate-existing',
      '--device', deviceId,
      '--console',
      // The bundle ID will be set separately when launching
    ]);

    _logProcess!.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _processLine(line);
    });

    _logProcess!.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _processLine(line);
    });
  }

  /// Launches the app on device (optionally paused with --start-stopped) and
  /// streams its console output as log lines. When `startStopped` is true the
  /// caller is responsible for attaching a debugger (lldb) to resume the
  /// process — JIT on tvOS 14+ requires this.
  Future<void> startLogStreamForBundle(
    String deviceId,
    String bundleId, {
    bool startStopped = false,
    bool disableServiceAuthCodes = false,
    bool disableServiceOriginCheck = false,
  }) async {
    // Wrap in `script -t 0 /dev/null` to convince devicectl it has a TTY and
    // forward child stdout. `--console` blocks the process until the app
    // exits, which is exactly what we want for a persistent log stream.
    final cmd = <String>[
      'script', '-t', '0', '/dev/null',
      'xcrun', 'devicectl', 'device', 'process', 'launch',
      '--device', deviceId,
      '--console',
      '--environment-variables', '{"OS_ACTIVITY_DT_MODE": "enable"}',
      if (startStopped) '--start-stopped',
      bundleId,
      // Launch arguments forwarded to the Flutter app's main(). These mirror
      // what flutter-iOS passes for a wirelessly-connected Core Device:
      // - vm-service-host=0.0.0.0 makes the Dart VM bind on every interface
      //   (default is loopback only, unreachable from the Mac).
      // - enable-dart-profiling so DevTools timeline is populated.
      // The service's two protections stay on unless the user switches one off.
      // They do not make every network a safe one: the app announces the token
      // over Bonjour.
      '--enable-dart-profiling',
      if (disableServiceAuthCodes) '--disable-service-auth-codes',
      if (disableServiceOriginCheck) '--disable-service-origin-check',
      '--vm-service-host=0.0.0.0',
    ];
    _logProcess = await globals.processManager.start(cmd);

    _logProcess!.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _processLine(line);
    });

    _logProcess!.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _processLine(line);
    });
  }

  // Lines we hide from the `flutter-tvos run` console because they're
  // implementation chatter (devicectl progress) or non-actionable system
  // framework warnings. Stock `flutter run` for iOS doesn't surface these,
  // so we shouldn't either. Verbose mode (`-v`) bypasses the filter via
  // printTrace.
  //
  // Devicectl progress chatter is timestamped like "07:49:03  Acquired ..."
  // and surrounding `script -t 0` adds "Script started/done" wrappers.
  // System log lines look like "2026-04-25 07:49:03.225578+0200 Runner[...]"
  // followed by a bracketed subsystem tag we want to drop.
  static final RegExp _devicectlProgress = RegExp(
    r'^\d{2}:\d{2}:\d{2}\s+(Acquired|Enabling|Establishing|Resolved|Granted)',
  );
  static final RegExp _scriptWrapper = RegExp(r'^Script (started|done), output file');
  static final RegExp _systemNoise = RegExp(
    r'\[(Scene|Storyboard|UIFocus|UIKitCore|FocusOverlay|'
    r'FocusEffect|PreviewsAgentExecutorLibrary)\]',
  );
  // The OS hang tracker self-suppresses while the debugger is attached, but
  // still emits a one-line breadcrumb. Drop the breadcrumb — if there were a
  // genuine hang the user wants to see, it would be reported (no debugger
  // attached → different message without this suffix).
  static final RegExp _benignHangDetected = RegExp(
    r'Hang detected:.*\(debugger attached, not reporting\)',
  );
  // BackBoardServices asks the app for a snapshot when it goes to background
  // (used for the app switcher thumbnail / suspended-state preview).
  // Flutter apps don't expose a synchronous UIKit view hierarchy for BBS to
  // snapshot, so the request always fails with `response-not-possible`. The
  // failure is harmless — the app continues to run and the OS just shows a
  // generic placeholder thumbnail. Logged on every background transition.
  static final RegExp _backboardSnapshotFailure = RegExp(
    r'\[Common\] Snapshot request 0x[0-9a-fA-F]+ complete with error:.*'
    r'BSActionErrorDomain.*response-not-possible',
  );
  static final List<String> _verbatimNoise = <String>[
    'Launched application with',
    'Waiting for the application to terminate',
    'CLIENT OF UIKIT REQUIRES UPDATE',
    // tvOS state-restoration trying to write a marker for an app that doesn't
    // explicitly opt into restoration. Self-recoverable and cosmetic.
    'Unable to create restoration in progress marker file',
    // System cache layer (asset/font cache) not finding its data file on
    // first launch and rebuilding it. The "Invalidating cache..." line is
    // the recovery, not a failure.
    'fopen failed for data file:',
    'Errors found! Invalidating cache...',
    // Apple's GameController.framework misreads the Siri Remote axis
    // descriptor on every launch. Bug present in every tvOS app, including
    // Apple's own — we just don't want it in the user's terminal.
    'Axis min is a CFBoolean but expected a CFNumber',
    // Companion line the kernel emits before/after the hang breadcrumb
    // we already filter via _benignHangDetected. Same self-suppress
    // signal — fires on every launch, hot reload, and hot restart while
    // the debugger is attached.
    'App is being debugged, do not track this hang',
  ];

  bool _isNoise(String line) {
    final String trimmed = line.trim();
    if (trimmed.isEmpty) {
      return true;
    }
    if (_devicectlProgress.hasMatch(trimmed)) {
      return true;
    }
    if (_scriptWrapper.hasMatch(trimmed)) {
      return true;
    }
    if (_systemNoise.hasMatch(line)) {
      return true;
    }
    if (_benignHangDetected.hasMatch(line)) {
      return true;
    }
    if (_backboardSnapshotFailure.hasMatch(line)) {
      return true;
    }
    for (final String n in _verbatimNoise) {
      if (line.contains(n)) {
        return true;
      }
    }
    return false;
  }

  void _processLine(String line) {
    if (_linesController.isClosed) {
      return;
    }
    if (_isNoise(line)) {
      _log.printTrace(line);
      return;
    }
    _linesController.add(line);
  }

  /// Processes a single line for testing.
  @visibleForTesting
  void processLogLine(String line) => _processLine(line);

  @override
  void dispose() {
    _logProcess?.kill();
    if (!_linesController.isClosed) {
      _linesController.close();
    }
  }

  @override
  Future<void> provideVmService(FlutterVmService connectedVmService) async {}
}

/// A log reader that captures logs from a tvOS simulator app via unified logging.
///
/// Uses `xcrun simctl spawn <device> log stream --style json` to capture
/// os_log output (where Flutter prints the VM service URL).
class TvosSimulatorLogReader implements DeviceLogReader {
  TvosSimulatorLogReader(this.name);

  final StreamController<String> _linesController = StreamController<String>.broadcast();

  Process? _logProcess;

  @override
  final String name;

  @override
  Stream<String> get logLines => _linesController.stream;

  /// Starts streaming unified logs from the simulator, filtered for the app.
  Future<void> startLogStream(String deviceId) async {
    // Only capture logs from the Flutter framework. This gives us the VM service
    // URL and Dart print() output without all the system framework noise.
    const predicate = 'senderImagePath ENDSWITH "/Flutter"';

    _logProcess = await globals.processManager.start(<String>[
      'xcrun',
      'simctl',
      'spawn',
      deviceId,
      'log',
      'stream',
      '--style',
      'json',
      '--predicate',
      predicate,
    ]);

    _logProcess!.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _onUnifiedLoggingLine(line);
    });

    _logProcess!.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((
      String line,
    ) {
      _onUnifiedLoggingLine(line);
    });
  }

  // Parse JSON-style unified log output to extract eventMessage.
  // Each log entry looks like: { ... "eventMessage" : "flutter: The Dart VM service is listening on ..." ... }
  static final RegExp _eventMessageRegex = RegExp(r'"eventMessage"\s*:\s*(".*?")');

  /// Processes a single line from the unified log stream.
  @visibleForTesting
  void processLogLine(String line) => _onUnifiedLoggingLine(line);

  void _onUnifiedLoggingLine(String line) {
    final Match? match = _eventMessageRegex.firstMatch(line);
    if (match != null) {
      final String rawMessage = match.group(1)!;
      try {
        final Object? decoded = jsonDecode(rawMessage);
        if (decoded is String && !_linesController.isClosed) {
          _linesController.add(decoded);
        }
      } on FormatException {
        // Non-JSON message, add raw
        if (!_linesController.isClosed) {
          _linesController.add(rawMessage);
        }
      }
    }
  }

  @override
  void dispose() {
    _logProcess?.kill();
    if (!_linesController.isClosed) {
      _linesController.close();
    }
  }

  @override
  Future<void> provideVmService(FlutterVmService connectedVmService) async {}
}

class TvosDevice extends Device {
  TvosDevice(
    super.id, {
    required this.name,
    required this.logger,
    required this.isSimulator,
    this.osVersion,
    this.modelCode,
    this.deviceSupportVersion,
  }) : super(
         category: Category.mobile,
         platformType: PlatformType.custom,
         ephemeral: true,
         logger: logger,
       );

  @override
  final String name;
  final Logger logger;
  final bool isSimulator;

  /// Human-readable OS version such as `tvOS 18.6 22M84` (physical) or
  /// `tvOS 18.4` (simulator). Used by [sdkNameAndVersion] so `flutter-tvos
  /// devices` shows the same version detail stock `flutter devices` does
  /// for iOS.
  final String? osVersion;

  /// Hardware model such as `AppleTV14,1`. Physical devices only.
  final String? modelCode;

  /// OS version and build as Xcode names its Device Support directories, such
  /// as `26.6 (23L773)`. Physical devices only.
  final String? deviceSupportVersion;

  /// The device's tvOS version, taken from the version segment of [osVersion]
  /// (`tvOS 26.6 23L773`, or a bare `26.6` from a simulator runtime).
  ///
  /// Null when the device reported no version at all. Deliberately anchored:
  /// devicectl can report a build with no version, leaving [osVersion] as the
  /// bare build (`23L773`), and reading a number out of the middle of that
  /// would answer "below 27" for what might be a tvOS 27 device — the one
  /// question this value is asked.
  ///
  /// Flutter 3.47.5 made [LLDB] take it. On 27 and later it sets the JIT
  /// breakpoint without `auto-continue` and drives the stops by hand
  /// (flutter/flutter#192810). What that changes for an Apple TV is the crash
  /// path, not the JIT: upstream's breakpoint never fires on this engine (the
  /// tvOS patch set maps JIT pages RWX up front and stubs the hook out), but
  /// manual stops also drop the `detach` stop hook, moving crash handling into
  /// lldb's stdout listener, which matches wording taken from an iOS
  /// transcript. Whether that holds over the CoreDevice tunnel is untested —
  /// see #84 — so this reports the device's real version, which is what
  /// upstream asks for and what will be right when tvOS does take that path.
  late final Version? tvosVersion = () {
    // The trailing guard is what rejects a build number: `23L773` starts with
    // digits, and `23` is not tvOS 23.
    final Match? match = RegExp(
      r'^(?:tvOS )?(\d+(?:\.\d+)*)(?![\dA-Za-z])',
    ).firstMatch(osVersion ?? '');
    return match == null ? null : Version.parse(match[1]);
  }();

  /// The [LLDB] a device debug session attaches with, created once per device.
  ///
  /// Split out of [startApp] and paired with [lldbFactory] so the version this
  /// hands over is reachable from a test: it is the whole reason the call
  /// exists, [LLDB] keeps it private, and nothing downstream reveals it.
  @visibleForTesting
  LLDB lldbForDebugSession(XcodeProjectInterpreter xcodeProjectInterpreter) =>
      _lldb ??= lldbFactory(this, xcodeProjectInterpreter, tvosVersion);

  /// How [lldbForDebugSession] builds one. Replaced in tests.
  @visibleForTesting
  LLDB Function(TvosDevice, XcodeProjectInterpreter, Version?) lldbFactory = _newLldb;

  static LLDB _newLldb(
    TvosDevice device,
    XcodeProjectInterpreter xcodeProjectInterpreter,
    Version? deviceVersion,
  ) => LLDB(
    logger: device.logger,
    processUtils: globals.processUtils,
    xcodeProjectInterpreter: xcodeProjectInterpreter,
    deviceVersion: deviceVersion,
  );

  late final TvosDeviceSupport deviceSupport = TvosDeviceSupport(
    homeDirectory: globals.fsUtils.homeDirPath == null
        ? null
        : globals.fs.directory(globals.fsUtils.homeDirPath),
    modelCode: modelCode,
    operatingSystemVersion: deviceSupportVersion,
    deviceId: id,
    xcodeVersion: globals.xcode?.currentVersion,
  );

  DeviceLogReader? _logReader;
  LLDB? _lldb;
  LLDBLogForwarder? _lldbLogForwarder;
  XcodeDebug? _xcodeDebug;

  /// How long to keep looking for the app's `_dartVmService._tcp` Bonjour
  /// record before declaring the VM Service unreachable.
  ///
  /// The Dart VM publishes the record when its service starts, but it can take
  /// seconds to reach this Mac's mDNS cache — longer on a cold cache, a busy
  /// network, or right after the Mac joins the LAN. A single short query loses
  /// that race often enough to be the difference between "hot reload works on
  /// device" and a session that connects to nothing, so poll until this
  /// deadline instead. Override with `FLUTTER_TVOS_MDNS_TIMEOUT_SECONDS`.
  ///
  /// Read exactly once per launch, into a local — the value is reported back to
  /// the user in the give-up message, and a getter that re-parses the
  /// environment on each access could quote a different number there than the
  /// one it actually enforced.
  Duration _resolveMdnsTimeout() {
    final String? raw = globals.platform.environment['FLUTTER_TVOS_MDNS_TIMEOUT_SECONDS'];
    if (raw == null) {
      return _defaultMdnsResolveTimeout;
    }
    final int? seconds = int.tryParse(raw);
    if (seconds == null || seconds <= 0) {
      // Silently falling back makes a typo look like it took effect.
      logger.printWarning(
        'Ignoring FLUTTER_TVOS_MDNS_TIMEOUT_SECONDS="$raw": expected a positive '
        'whole number of seconds. Using '
        '${_defaultMdnsResolveTimeout.inSeconds}s.',
      );
      return _defaultMdnsResolveTimeout;
    }
    return Duration(seconds: seconds);
  }

  static const Duration _defaultMdnsResolveTimeout = Duration(seconds: 60);

  /// [_resolveMdnsTimeout], for tests. The retry loop itself drives the
  /// `MDnsVmServiceDiscovery` singleton and cannot be covered without injecting
  /// that global, but the override parsing is worth pinning: a wrong value here
  /// silently changes how long a device run waits before giving up.
  @visibleForTesting
  Duration resolveMdnsTimeoutForTesting() => _resolveMdnsTimeout();

  /// Exposed so the devicectl-host gate can be pinned: a `*.coredevice.local`
  /// name from a device whose tunnel is down must be rejected, or it
  /// short-circuits the mDNS retry budget with a URI nothing can dial.
  @visibleForTesting
  Future<bool> hostResolvesForTesting(String host) => _hostResolves(host);

  /// Per-attempt mDNS query window inside the resolve timeout, and also the
  /// pacing of the retry loop.
  ///
  /// Short, so a query that starts before the record is published is retried
  /// rather than consuming the whole budget. It is *not* a lower bound on how
  /// long an attempt takes: `queryForLaunch` can return in milliseconds — most
  /// importantly when macOS denies Local Network access, where the underlying
  /// socket error is caught and turned into an empty result immediately. The
  /// loop therefore paces itself against this window rather than assuming each
  /// attempt consumed it.
  static const Duration _mdnsAttemptTimeout = Duration(seconds: 5);

  /// How often the devicectl fallback may be consulted while polling. Keyed on
  /// elapsed time, not attempt count: attempts are not reliably spaced (see
  /// [_mdnsAttemptTimeout]), and this path spawns `xcrun devicectl`.
  static const Duration _devicectlProbeInterval = Duration(seconds: 25);

  /// Attaches [lldb] to the app process [pid] and resumes it, giving up after
  /// [timeout]. Returns whether the debugger attached.
  ///
  /// lldb's own output goes to the verbose log. The one line that is surfaced
  /// is lldb reporting that it is reading system libraries from the device,
  /// which on an Apple TV means the tvOS Device Support copy is missing,
  /// unfinished or stale; [deviceSupport] turns that into a warning naming the
  /// directory. [LLDB] forwards log lines only once it has attached, lets that
  /// line through once per session, and not at all if its slow-attach timer
  /// has already warned, so this covers symbol reads during the run, not
  /// during a slow attach.
  @visibleForTesting
  Future<bool> attachLldb({
    required LLDB lldb,
    required LLDBLogForwarder lldbLogForwarder,
    required int pid,
    required BuildMode mode,
    required Duration timeout,
  }) {
    lldbLogForwarder.logLines.listen((String line) {
      logger.printTrace('[lldb] $line');
      if (LLDB.missingSymbolsPattern.hasMatch(line)) {
        final String? warning = deviceSupport.missingSymbolsWarning(warnWhenSymbolsExist: true);
        if (warning != null) {
          logger.printWarning(warning);
        }
      }
    });
    // lldb.attachAndStart only warns after 60s — it never gives up on its own.
    // Over the wireless CoreDevice tunnel the attach can otherwise hang forever,
    // so cap it here. The cap is generous (see [_lldbAttachTimeout]) because on
    // tvOS the lldb path is the only one that sustains a debug session, and a
    // too-short cap abandons attaches that would have succeeded.
    return lldb
        .attachAndStart(
          deviceId: id,
          appProcessId: pid,
          lldbLogForwarder: lldbLogForwarder,
          mode: mode,
          deviceSupport: deviceSupport,
        )
        .timeout(
          timeout,
          onTimeout: () {
            logger.printTrace('lldb attach timed out after ${timeout.inSeconds}s; falling back.');
            return false;
          },
        );
  }

  /// How long to wait for lldb to attach over the (wireless-only) CoreDevice
  /// tunnel before giving up. Apple TV has no USB data port, so the lldb attach
  /// always goes through the network tunnel, which is slower and more variable
  /// than a cabled iOS device — attaches that ultimately succeed can take well
  /// over a minute on a busy/cold tunnel. This is deliberately generous so we
  /// don't abandon an attach that would have worked (the lldb path is the only
  /// one that sustains a debug session on tvOS). Override with
  /// `FLUTTER_TVOS_LLDB_ATTACH_TIMEOUT_SECONDS` for slow networks.
  Duration get _lldbAttachTimeout {
    final String? raw = globals.platform.environment['FLUTTER_TVOS_LLDB_ATTACH_TIMEOUT_SECONDS'];
    final int? seconds = raw == null ? null : int.tryParse(raw);
    return Duration(seconds: seconds != null && seconds > 0 ? seconds : 180);
  }

  @override
  Future<TargetPlatform> get targetPlatform async => TargetPlatform.ios;

  /// arm64 on an Apple TV and on the Simulator alike: the one architecture the
  /// tvOS engine is built for (`tvos_debug_sim_arm64`, `tvos_<mode>_arm64`)
  /// and the app is built as. Required by `Device` since Flutter 3.50, which
  /// reports it in `devices --machine` and to the daemon.
  @override
  Future<CpuArch> get cpuArch async => CpuArch.arm64;

  // Override the display name so `flutter-tvos devices` shows `tvos` in the
  // platform column instead of the inherited `ios`. The build pipeline still
  // sees `TargetPlatform.ios` (we ride on the iOS toolchain), but at the user
  // surface tvOS devices are clearly distinct.
  @override
  Future<String> get targetPlatformDisplayName async => 'tvos';

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> get isLocalEmulator async => isSimulator;

  @override
  Future<String?> get emulatorId async => isSimulator ? id : null;

  @override
  Future<String> get sdkNameAndVersion async => osVersion ?? 'tvOS';

  @override
  bool supportsRuntimeMode(BuildMode buildMode) => buildMode != BuildMode.jitRelease;

  @override
  Future<bool> isAppInstalled(covariant ApplicationPackage app, {String? userIdentifier}) async =>
      false;

  @override
  Future<bool> isLatestBuildInstalled(covariant ApplicationPackage app) async => false;

  @override
  Future<bool> installApp(covariant ApplicationPackage app, {String? userIdentifier}) async {
    final tvosApp = app as TvosApp;

    // Prefer Release bundle if present (device/release builds); fall back to Debug.
    String appPath = tvosApp.bundlePath(BuildMode.release, isSimulator: isSimulator);
    if (!globals.fs.directory(appPath).existsSync()) {
      appPath = tvosApp.bundlePath(BuildMode.debug, isSimulator: isSimulator);
    }

    if (isSimulator) {
      final RunResult result = await globals.processUtils.run(<String>[
        'xcrun',
        'simctl',
        'install',
        id,
        appPath,
      ]);
      if (result.exitCode != 0) {
        logger.printError('simctl install failed:\n${result.stderr}');
        return false;
      }
      return true;
    }

    // Physical device: use devicectl
    logger.printTrace('Installing on physical Apple TV ($id)...');

    final RunResult result = await globals.processUtils.run(<String>[
      'xcrun',
      'devicectl',
      'device',
      'install',
      'app',
      '--device',
      id,
      appPath,
    ]);

    if (result.exitCode != 0) {
      logger.printError('devicectl install failed:\n${result.stderr}');
      return false;
    }
    return true;
  }

  @override
  Future<bool> uninstallApp(covariant ApplicationPackage app, {String? userIdentifier}) async {
    if (isSimulator) {
      final RunResult result = await globals.processUtils.run(<String>[
        'xcrun',
        'simctl',
        'uninstall',
        id,
        app.id,
      ]);
      return result.exitCode == 0;
    }

    // Physical device: use devicectl to uninstall
    final RunResult result = await globals.processUtils.run(<String>[
      'xcrun',
      'devicectl',
      'device',
      'uninstall',
      'app',
      '--device',
      id,
      app.id,
    ]);
    return result.exitCode == 0;
  }

  @override
  Future<LaunchResult> startApp(
    covariant ApplicationPackage? package, {
    String? mainPath,
    String? route,
    required DebuggingOptions debuggingOptions,
    Map<String, Object?> platformArgs = const <String, Object?>{},
    bool prebuiltApplication = false,
    String? userIdentifier,
  }) async {
    if (!isSimulator &&
        debuggingOptions.disableServiceOriginCheck &&
        debuggingOptions.disableServiceAuthCodes) {
      throwToolExit(
        '--disable-service-origin-check and --disable-service-auth-codes '
        'cannot be used together on a physical Apple TV.',
      );
    }

    final FlutterProject project = FlutterProject.current();

    // 1. Build the tvOS app (unless prebuilt)
    if (!prebuiltApplication) {
      final tvosBuildInfo = TvosBuildInfo(
        debuggingOptions.buildInfo,
        targetArch: 'arm64',
        simulator: isSimulator,
      );

      logger.printTrace('Building tvOS application...');
      await TvosBuilder.buildBundle(
        project: project,
        tvosBuildInfo: tvosBuildInfo,
        targetFile: mainPath ?? 'lib/main.dart',
      );
    }

    if (isSimulator) {
      return _startAppOnSimulator(project, package, debuggingOptions);
    } else {
      return _startAppOnDevice(project, package, debuggingOptions);
    }
  }

  Future<LaunchResult> _startAppOnSimulator(
    FlutterProject project,
    ApplicationPackage? package,
    DebuggingOptions debuggingOptions,
  ) async {
    // 2. Determine app bundle path
    final configuration = debuggingOptions.buildInfo.isDebug ? 'Debug' : 'Release';
    final String appPath = globals.fs.path.join(
      project.directory.path,
      'build',
      'tvos',
      '$configuration-appletvsimulator',
      'Runner.app',
    );

    if (!globals.fs.directory(appPath).existsSync()) {
      logger.printError('App bundle not found at: $appPath');
      return LaunchResult.failed();
    }

    // 3. Boot simulator and open Simulator.app window
    await globals.processUtils.run(<String>['xcrun', 'simctl', 'boot', id]);
    await globals.processUtils.run(<String>['open', '-a', 'Simulator']);

    // 4. Install app
    logger.printStatus('Installing and launching...');
    logger.printTrace('Installing on Apple TV simulator ($id)...');
    final RunResult installResult = await globals.processUtils.run(<String>[
      'xcrun',
      'simctl',
      'install',
      id,
      appPath,
    ]);
    if (installResult.exitCode != 0) {
      logger.printError('simctl install failed: ${installResult.stderr}');
      return LaunchResult.failed();
    }

    // 5. Determine bundle ID
    final String bundleId = package?.id ?? _readBundleId(project);

    // 6. Start log stream BEFORE launching so we don't miss the VM service URL
    logger.printTrace('Launching $bundleId on Apple TV...');
    final logReader = (_logReader ??= TvosSimulatorLogReader(name)) as TvosSimulatorLogReader;
    await logReader.startLogStream(id);

    // 7. Launch the app
    final RunResult launchResult = await globals.processUtils.run(<String>[
      'xcrun',
      'simctl',
      'launch',
      id,
      bundleId,
    ]);
    if (launchResult.exitCode != 0) {
      logger.printError('simctl launch failed: ${launchResult.stderr}');
      return LaunchResult.failed();
    }

    // 8. Discover VM service URI from unified log stream
    final discovery = ProtocolDiscovery.vmService(logReader, ipv6: false, logger: logger);

    final Uri? vmServiceUri = await discovery.uri.timeout(
      const Duration(seconds: 30),
      onTimeout: () => null,
    );
    await discovery.cancel();

    if (vmServiceUri != null) {
      // HotRunner prints "A Dart VM Service on <device> is available at: ..."
      // and the DevTools URL itself once it has connected, so we only trace
      // here to avoid duplicating the line stock flutter doesn't print.
      logger.printTrace('VM service available at: $vmServiceUri');
      return LaunchResult.succeeded(vmServiceUri: vmServiceUri);
    }

    return LaunchResult.succeeded();
  }

  Future<LaunchResult> _startAppOnDevice(
    FlutterProject project,
    ApplicationPackage? package,
    DebuggingOptions debuggingOptions,
  ) async {
    // 2. Determine app bundle path
    final configuration = debuggingOptions.buildInfo.isDebug ? 'Debug' : 'Release';
    final String appPath = globals.fs.path.join(
      project.directory.path,
      'build',
      'tvos',
      '$configuration-appletvos',
      'Runner.app',
    );

    if (!globals.fs.directory(appPath).existsSync()) {
      logger.printError('App bundle not found at: $appPath');
      return LaunchResult.failed();
    }

    // 3. Install app on physical device
    logger.printStatus('Installing and launching...');
    logger.printTrace('Installing on Apple TV ($id)...');
    final RunResult installResult = await globals.processUtils.run(<String>[
      'xcrun',
      'devicectl',
      'device',
      'install',
      'app',
      '--device',
      id,
      appPath,
    ]);
    logger.printTrace(installResult.stdout);
    if (installResult.exitCode != 0) {
      logger.printError('devicectl install failed: ${installResult.stderr}');
      return LaunchResult.failed();
    }

    // 4. Determine bundle ID
    final String bundleId = package?.id ?? _readBundleId(project);

    // tvOS LaunchServices needs a moment after install to index the new
    // bundle. Without this pause, the immediate `devicectl process launch`
    // fails with "application is not installed" even though the install just
    // reported success (launchServicesIdentifier in the install output is
    // "unknown" at this point, which is the giveaway). Poll until the app
    // shows up in `devicectl device info apps`, up to 15s.
    //
    // The install URL we get here is reused for `_findAppPid` below — it
    // saves an otherwise-redundant `devicectl info apps` round-trip that
    // would have happened immediately after this one.
    logger.printTrace('Waiting for $bundleId to register...');
    final String? installUrl = await _waitForAppRegistration(id, bundleId);
    if (installUrl == null) {
      logger.printError(
        'Timed out waiting for $bundleId to register on the device. '
        'The app was installed but LaunchServices did not index it.',
      );
      return LaunchResult.failed();
    }

    // 5. Launch with console output to capture VM service URL.
    // Debug builds need JIT, which tvOS 14+ only allows when a debugger is
    // attached. Launch `--start-stopped`, then attach lldb (mirrors what
    // Xcode does) and resume the process.
    // Debug mode on a physical Apple TV ALWAYS needs a debugger: the engine's
    // ptrace_check (`ptrace(PT_TRACE_ME)`) refuses to create a FlutterEngine in
    // debug mode unless the process is traced, and lldb is the only tracer
    // available via the tooling on tvOS. So `enable-lldb-debugging: false` is
    // NOT honoured here — without lldb the app aborts with "Cannot create a
    // FlutterEngine instance in debug mode". For fast, lldb-free debug
    // iteration use the tvOS *simulator* (JIT works there without a debugger).
    final bool needsDebugger = debuggingOptions.buildInfo.isDebug;
    logger.printTrace('Launching $bundleId on Apple TV...');
    final logReader =
        (_logReader ??= TvosPhysicalDeviceLogReader(name)) as TvosPhysicalDeviceLogReader;
    await logReader.startLogStreamForBundle(
      id,
      bundleId,
      startStopped: needsDebugger,
      disableServiceAuthCodes: debuggingOptions.disableServiceAuthCodes,
      disableServiceOriginCheck: debuggingOptions.disableServiceOriginCheck,
    );

    if (needsDebugger) {
      // Path 1: lldb (fast when it works). On a USB-attached Apple TV this is
      // reliable; over a wireless tunnel the attach can stall or drop the
      // CoreDevice connection.
      var attached = false;
      final int? pid = await _findAppPid(id, bundleId, installUrl: installUrl);
      if (pid != null) {
        logger.printTrace('Attaching lldb to pid $pid for JIT debugging...');
        final LLDBLogForwarder lldbForwarder = _lldbLogForwarder ??= LLDBLogForwarder();
        // 3.47.0 made xcodeProjectInterpreter required — LLDB now reads the
        // Xcode version to decide whether it needs the `process interrupt`
        // stop-hook dance. Stock flutter_tools receives it as an injected
        // non-null parameter; we only have the nullable context lookup, so
        // name the problem rather than force-unwrapping into a bare
        // "Null check operator used on a null value" mid-launch.
        final XcodeProjectInterpreter? interpreter = globals.xcodeProjectInterpreter;
        if (interpreter == null) {
          throwToolExit(
            'Cannot start a debug session on this Apple TV: Xcode project '
            'tooling is unavailable (no XcodeProjectInterpreter in this '
            'context).\n'
            'Check `flutter-tvos doctor` — this usually means Xcode or its '
            'command-line tools are not installed or not selected.',
          );
        }
        final LLDB lldb = lldbForDebugSession(interpreter);
        attached = await attachLldb(
          lldb: lldb,
          lldbLogForwarder: lldbForwarder,
          pid: pid,
          mode: debuggingOptions.buildInfo.mode,
          timeout: _lldbAttachTimeout,
        );
      }

      if (!attached) {
        // Path 2: Xcode debugger fallback — the same path stock Flutter uses
        // for iOS Core Devices (devices.dart `_startAppOnCoreDevice`), and the
        // mechanism Xcode itself uses to reliably debug a wirelessly-paired
        // Apple TV. Tear down our devicectl launch + lldb first so Xcode can
        // take the device over cleanly, then let Xcode install/launch/attach.
        logger.printStatus(
          'lldb debugging did not attach — falling back to the Xcode debugger. '
          'You may be prompted to allow controlling Xcode '
          '(Settings ▸ Privacy & Security ▸ Automation).',
        );
        await _teardownDeviceLaunch();
        final bool xcodeStarted = await _launchViaXcodeDebugger(
          project: project,
          debuggingOptions: debuggingOptions,
        );
        if (!xcodeStarted) {
          // Both debug paths failed. The app itself usually *did* install and
          // launch (you may see it on the TV), but no debugger could attach and
          // hold the session — and tvOS debug mode (JIT) aborts without a
          // persistent debugger. The Xcode automation fallback in particular
          // does not reliably sustain a session on tvOS, so the usual cause is a
          // slow or stale CoreDevice tunnel. Give the user concrete remedies
          // instead of a bare failure.
          logger.printError(
            'Could not attach a debugger to the app on this Apple TV, so the '
            'debug session could not start (the app may briefly appear on the TV '
            'and then exit — tvOS debug mode requires an attached debugger).\n'
            '\n'
            'Apple TV debugging is wireless-only and depends on the CoreDevice '
            'tunnel. Things to try, in order:\n'
            '  1. Restart the Apple TV (Settings ▸ System ▸ Restart) to reset the '
            'tunnel, then run again — a cold/stale tunnel is the most common cause.\n'
            '  2. Make sure the Apple TV and this Mac are on the same Wi-Fi/LAN, '
            'and that the Mac has Local Network permission '
            '(System Settings ▸ Privacy & Security ▸ Local Network).\n'
            '  3. Re-run — the lldb attach over the tunnel can be slow; it is '
            'given ${_lldbAttachTimeout.inSeconds}s (override with '
            'FLUTTER_TVOS_LLDB_ATTACH_TIMEOUT_SECONDS).\n'
            '  4. For fast debug iteration without the device, use the tvOS '
            'simulator (JIT works there without a debugger).',
          );
          return LaunchResult.failed();
        }
        // Xcode launched the app; its console output isn't routed through our
        // log reader, so resolve the VM Service purely via mDNS (Bonjour) using
        // the device's LAN IP — exactly how stock iOS resolves it for wireless.
        //
        // This can throwToolExit (multiple Dart VM services on the LAN, or
        // denied macOS Local Network permission). The app is already running
        // under the Xcode debugger at this point, so a throw escaping here would
        // crash `run` and leave that debug session attached with no teardown.
        // Catch it and degrade gracefully to a launched-but-no-hot-reload
        // result with an actionable warning (see below).
        Uri? xcodeUri;
        try {
          xcodeUri = await MDnsVmServiceDiscovery.instance!.getVMServiceUriForAttach(
            bundleId,
            this,
            useDeviceIPAsHost: true,
            timeout: const Duration(seconds: 60),
          );
        } on Object catch (e) {
          logger.printTrace('mDNS VM Service lookup failed: $e');
        }
        if (xcodeUri != null) {
          logger.printTrace('VM service (via Xcode + mDNS) available at: $xcodeUri');
          return LaunchResult.succeeded(
            vmServiceUri: await vmServiceUriForTool(xcodeUri, debuggingOptions),
          );
        }
        // Returning succeeded() with no vmServiceUri makes the resident runner
        // report success while hot reload / DevTools silently do nothing — warn
        // so the user isn't left with a mute, broken-feeling session.
        logger.printWarning(
          'App launched via Xcode, but its Dart VM Service was not found over '
          'mDNS within 60s — hot reload, hot restart, and DevTools will be '
          'unavailable. Check that this Mac has Local Network permission '
          '(System Settings ▸ Privacy & Security ▸ Local Network) and that the '
          'Apple TV is on the same network.',
        );
        return LaunchResult.succeeded();
      }
    }

    // 6. Discover the Mac-reachable VM service URI. Two paths run in parallel:
    //    a) ProtocolDiscovery scans the console stream and finds the loopback
    //       URL (e.g. http://127.0.0.1:52281/) printed by the Dart VM. That
    //       host isn't reachable from the Mac, but the port is real.
    //    b) MDnsVmServiceDiscovery looks for the `_dartVmService._tcp.local`
    //       Bonjour record the Dart VM publishes, which gives us the device's
    //       LAN IP and the same port. With --vm-service-host=0.0.0.0 set on
    //       the launch line, this URL IS reachable from the Mac.
    //    We prefer (b). If mDNS fails but (a) succeeded, we substitute the
    //    device IP we resolved separately so DevTools can still connect.
    final discovery = ProtocolDiscovery.vmService(logReader, ipv6: false, logger: logger);

    Uri? vmServiceUri = await discovery.uri.timeout(
      const Duration(seconds: 30),
      onTimeout: () => null,
    );
    await discovery.cancel();

    if (vmServiceUri != null &&
        (vmServiceUri.host == '127.0.0.1' || vmServiceUri.host == '0.0.0.0')) {
      // Console URL host is unreachable from the Mac. Resolve the device's LAN
      // address, then keep the port and auth path we already have.
      final Duration budget = _resolveMdnsTimeout();
      final Uri? reachable = await _resolveReachableVmServiceUri(
        bundleId: bundleId,
        deviceId: id,
        deviceUri: vmServiceUri,
        budget: budget,
      );
      if (reachable == null) {
        // Handing back the unreachable URI is not an option: the resident
        // runner accepts it and then retries forever against 0.0.0.0
        // ("Connection refused"), so the session looks alive while hot reload
        // never works and nothing says why.
        //
        // Neither is returning LaunchResult.succeeded() with no URI. The runner
        // turns an absent URI into an empty vmServiceUris stream, whose onDone
        // completes with "connection to device ended too early" — so the
        // message below would be immediately followed by an unrelated error
        // blaming the device connection, which is the same confusion this whole
        // path exists to remove. Exit on the explanation instead.
        //
        // The app is left running on the TV deliberately: it is healthy, and
        // the user may want to keep looking at it while fixing permissions.
        throwToolExit(
          'App launched on this Apple TV, but its Dart VM Service could not be '
          'reached within ${budget.inSeconds}s — hot reload, hot restart, and '
          'DevTools are unavailable.\n'
          '\n'
          'The app itself is fine and is still running on the device. It '
          'advertises its VM Service over Bonjour, so this is almost always a '
          'local-network problem on the Mac side:\n'
          '  1. Grant this terminal Local Network permission (System Settings ▸ '
          'Privacy & Security ▸ Local Network), then run again.\n'
          '  2. Check the Apple TV is on the same Wi-Fi/LAN as this Mac.\n'
          '  3. Quit any older copy of this app still running on the Apple TV — '
          'a stale instance advertises a second service for the same bundle id.\n'
          '\n'
          'Raise the wait with FLUTTER_TVOS_MDNS_TIMEOUT_SECONDS if this device '
          'is simply slow to publish.',
        );
      }
      vmServiceUri = await vmServiceUriForTool(reachable, debuggingOptions);
    }

    if (vmServiceUri != null) {
      // Suppressed: HotRunner prints the user-facing VM service + DevTools
      // URLs once it has connected, matching stock `flutter run`.
      logger.printTrace('VM service available at: $vmServiceUri');
      return LaunchResult.succeeded(vmServiceUri: vmServiceUri);
    }

    // The app is installed and launched, but we never resolved a reachable VM
    // Service URI — returning a bare succeeded() makes the runner report success
    // while hot reload / DevTools silently do nothing. Tell the user why.
    logger.printWarning(
      'App launched, but its Dart VM Service was not found within the timeout — '
      'hot reload, hot restart, and DevTools will be unavailable. Check that '
      'this Mac has Local Network permission (System Settings ▸ Privacy & '
      'Security ▸ Local Network) and that the Apple TV is on the same network.',
    );
    return LaunchResult.succeeded();
  }

  /// Where `run` finds the VM Service that is at [deviceUri], an address of the
  /// Apple TV itself.
  ///
  /// That is a port on this Mac; see [relayVmService]. With
  /// `--disable-service-origin-check` the service accepts requests sent to its
  /// own address, and somebody on the network is meant to use that address, so
  /// it is printed and used as it is.
  @visibleForTesting
  Future<Uri> vmServiceUriForTool(Uri deviceUri, DebuggingOptions debuggingOptions) async {
    if (debuggingOptions.disableServiceOriginCheck) {
      await portForwarder.dispose();
      logger.printStatus('The Dart VM Service on the Apple TV is available at: $deviceUri');
      return deviceUri;
    }
    return relayVmService(deviceUri, hostPort: debuggingOptions.hostVmServicePort);
  }

  /// Relays a port on this Mac to the VM Service at [deviceUri], an address of
  /// the Apple TV itself, and returns the address to use instead.
  ///
  /// The service refuses requests addressed to the device; see
  /// [TvosVmServiceForward]. Ports that an earlier app left open are closed.
  Future<Uri> relayVmService(Uri deviceUri, {int? hostPort}) async {
    await _portForwarder.dispose();
    try {
      final Uri local = await _portForwarder.forwardUri(deviceUri, hostPort: hostPort);
      logger.printTrace('Relaying $local to the VM Service at $deviceUri');
      return local;
    } on Object catch (e) {
      // Nothing better to offer than the address that answers 403.
      logger.printWarning(
        'Could not open a port on this Mac for the connection to the Apple TV, so '
        'hot reload and DevTools will not work: $e',
      );
      return deviceUri;
    }
  }

  /// Tears down the in-flight devicectl `--console` launch and lldb session so
  /// the Xcode debugger can take the device over cleanly. Killing the
  /// `--console` launch process (held by the log reader) terminates the
  /// `--start-stopped` app instance on the device.
  Future<void> _teardownDeviceLaunch() async {
    unawaited(portForwarder.dispose());
    _lldb?.exit();
    _lldb = null;
    unawaited(_lldbLogForwarder?.exit());
    _lldbLogForwarder = null;
    _logReader?.dispose();
    _logReader = null;
  }

  /// Launches + debugs the app through Xcode (AppleScript automation), mirroring
  /// stock Flutter's iOS Core Device Xcode fallback
  /// (`IOSCoreDeviceLauncher.launchAppWithXcodeDebugger`). Xcode reliably
  /// establishes the debugserver connection to a wirelessly-paired Apple TV,
  /// which is what makes on-device debug + hot reload + DevTools work.
  Future<bool> _launchViaXcodeDebugger({
    required FlutterProject project,
    required DebuggingOptions debuggingOptions,
  }) async {
    final Directory tvosDir = project.directory.childDirectory('tvos');
    final Directory workspace = tvosDir.childDirectory('Runner.xcworkspace');
    final Directory xcodeproj = tvosDir.childDirectory('Runner.xcodeproj');
    if (!workspace.existsSync()) {
      logger.printError(
        'Xcode debugger fallback unavailable: ${workspace.path} not found. '
        'Run the app once so CocoaPods generates the workspace, or attach the '
        'Apple TV via USB for lldb debugging.',
      );
      return false;
    }

    // This fallback fires *because* something already went wrong (lldb didn't
    // attach), so don't compound it with a force-unwrap crash. On a box where
    // Xcode isn't selected (`xcode-select` → Command Line Tools, fresh CI),
    // `globals.xcode` is null; fail with an actionable message instead of a bare
    // "Null check operator used on a null value". Upstream IOSDevice passes the
    // nullable `globals.xcode` for the same reason.
    final Xcode? xcode = globals.xcode;
    if (xcode == null) {
      logger.printError(
        'Xcode is required for the wireless debug fallback but is not selected.\n'
        'Open Xcode once, or run '
        '`sudo xcode-select -s /Applications/Xcode.app`, '
        'or attach the Apple TV via USB for lldb debugging.',
      );
      return false;
    }

    final xcodeDebug = XcodeDebug(
      logger: logger,
      processManager: globals.processManager,
      xcode: xcode,
      fileSystem: globals.fs,
    );
    _xcodeDebug = xcodeDebug;

    // Ensure the Runner scheme has a debugger launch action (Xcode needs it to
    // attach the debugger when it runs the scheme). This is read-only
    // validation, but upstream `ensureXcodeDebuggerLaunchAction` throwToolExits
    // when the scheme's Run action doesn't select the LLDB debugger — guard it
    // so a misconfigured scheme returns false (→ "Failed to start a debug
    // session") instead of aborting the whole `run`.
    final File schemeFile = xcodeproj
        .childDirectory('xcshareddata')
        .childDirectory('xcschemes')
        .childFile('Runner.xcscheme');
    if (schemeFile.existsSync()) {
      try {
        xcodeDebug.ensureXcodeDebuggerLaunchAction(schemeFile);
      } on Object catch (e) {
        logger.printError(
          'Could not prepare the Runner scheme for debugging: $e\n'
          'Open tvos/Runner.xcodeproj in Xcode and make sure the Runner '
          "scheme's Run action uses the LLDB debugger.",
        );
        return false;
      }
    }

    final debugProject = XcodeDebugProject(
      scheme: 'Runner',
      xcodeWorkspace: workspace,
      xcodeProject: xcodeproj,
      hostAppProjectName: 'Runner',
      verboseLogging: logger.isVerbose,
    );

    // Xcode identifies devices by their hardware UDID (00008110-…), not the
    // CoreDevice identifier (a GUID) that `devicectl` and our [id] use. Resolve
    // and pass the UDID so Xcode can find the target device.
    final String? resolvedUdid = await _resolveDeviceUdid(id);
    if (resolvedUdid == null) {
      logger.printTrace(
        'Could not resolve a hardware UDID; passing the CoreDevice id "$id" to '
        'Xcode. If Xcode reports the device cannot be found, this is why.',
      );
    }
    final String xcodeDeviceId = resolvedUdid ?? id;

    return xcodeDebug.debugApp(
      project: debugProject,
      deviceId: xcodeDeviceId,
      launchArguments: xcodeLaunchArguments(debuggingOptions),
    );
  }

  /// What the app is launched with through Xcode: the arguments stock iOS uses,
  /// without the ones that are only for ios-deploy (Core Devices are debugged
  /// through Xcode), and with those the devicectl launch always adds, so that
  /// the VM Service can be reached over the network and DevTools has a timeline.
  @visibleForTesting
  static List<String> xcodeLaunchArguments(DebuggingOptions debuggingOptions) {
    final List<String> arguments = debuggingOptions.getIOSLaunchArguments(
      EnvironmentType.physical,
      null,
      const <String, Object?>{},
      interfaceType: DeviceConnectionInterface.wireless,
    )..removeWhere((String a) => a == '--enable-checked-mode' || a == '--verify-entry-points');
    for (final flag in <String>['--vm-service-host=0.0.0.0', '--enable-dart-profiling']) {
      if (!arguments.contains(flag)) {
        arguments.add(flag);
      }
    }
    return arguments;
  }

  /// Resolves the device's hardware UDID (`00008110-…`) from its CoreDevice
  /// identifier. Xcode's automation matches devices by UDID, not the GUID
  /// `devicectl` uses.
  Future<String?> _resolveDeviceUdid(String deviceId) async {
    final Directory tmp = globals.fs.systemTempDirectory.createTempSync('devicectl_udid.');
    try {
      final File out = tmp.childFile('info.json');
      final RunResult r = await globals.processUtils.run(<String>[
        'xcrun',
        'devicectl',
        'device',
        'info',
        'details',
        '--device',
        deviceId,
        '--json-output',
        out.path,
      ]);
      if (r.exitCode != 0 || !out.existsSync()) {
        logger.printTrace(
          'devicectl UDID lookup failed (exit ${r.exitCode}); '
          'falling back to the raw device id. stderr: ${r.stderr}',
        );
        return null;
      }
      final String? udid = parseDeviceUdid(out.readAsStringSync());
      if (udid == null) {
        logger.printTrace(
          'devicectl returned 0 but no result.hardwareProperties.udid was '
          'found (JSON shape may have changed); falling back to the raw id.',
        );
      }
      return udid;
    } on Object catch (e) {
      logger.printTrace('Failed to resolve device UDID: $e');
      return null;
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  /// Extracts the hardware UDID (e.g. `00008110-00114D2E36F0A01E`) from the JSON
  /// emitted by `xcrun devicectl device info details --json-output`. Returns
  /// null if the JSON is malformed or has no `result.hardwareProperties.udid`.
  ///
  /// Xcode's automation identifies a device by this UDID, whereas `devicectl`
  /// and [id] use the CoreDevice identifier (a GUID).
  static String? parseDeviceUdid(String jsonOutput) {
    try {
      final dynamic decoded = jsonDecode(jsonOutput);
      final dynamic result = (decoded is Map) ? decoded['result'] : null;
      final dynamic hw = (result is Map) ? result['hardwareProperties'] : null;
      if (hw is Map && hw['udid'] is String) {
        return hw['udid'] as String;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  /// Resolves a Mac-reachable VM Service URI for an app whose advertised URI
  /// carries an unreachable host (`0.0.0.0` because we launch with
  /// `--vm-service-host=0.0.0.0`, or `127.0.0.1`).
  ///
  /// Keeps [deviceUri]'s port and auth path — only the host is wrong. Returns
  /// null if nothing reachable turned up within [budget].
  ///
  /// Two sources, in order of reliability on a wirelessly-paired Apple TV:
  ///
  ///  1. **Bonjour** (`_dartVmService._tcp`), which the Dart VM publishes
  ///     itself. Matched on the device port rather than the device name: the
  ///     SRV target is the hardware-suffixed Bonjour name (e.g.
  ///     `Bedroom-C4F7C15554D7.local.`), which never equals [Device.name]. The
  ///     port match also keeps us off a *stale* instance of the same bundle id
  ///     still running on the TV, which advertises a second service.
  ///  2. **devicectl's hostname**, which is only *usable* while the CoreDevice
  ///     tunnel is up. A LAN-paired Apple TV reports `tunnelState:
  ///     "disconnected"` with no `networkAddresses` and no `localHostnames`,
  ///     but it still lists `potentialHostnames` — names that resolve for
  ///     nobody once the tunnel is down. Anything this path offers is
  ///     therefore checked with [_hostResolves] before it is trusted, so a
  ///     bonus path can never pre-empt the Bonjour retries below. It shells
  ///     out, so it is tried sparingly — see [_devicectlProbeInterval].
  Future<Uri?> _resolveReachableVmServiceUri({
    required String bundleId,
    required String deviceId,
    required Uri deviceUri,
    required Duration budget,
  }) async {
    final int devicePort = deviceUri.port;
    final String authPath = deviceUri.path;
    final elapsed = Stopwatch()..start();
    var attempt = 0;
    Duration lastDevicectlProbe = Duration.zero;
    var probedDevicectl = false;

    while (elapsed.elapsed < budget) {
      attempt++;
      final Duration attemptStarted = elapsed.elapsed;
      try {
        // `queryForLaunch` is annotated `@visibleForTesting` upstream, but it
        // is the only iOS-mDNS code path that handles paired-but-LAN-resolved
        // Apple TVs. Stock Flutter's iOS device manager calls it the same way
        // for the physical-device flow.
        final MDnsVmServiceDiscoveryResult? result =
            // ignore: invalid_use_of_visible_for_testing_member
            await MDnsVmServiceDiscovery.instance!.queryForLaunch(
              applicationId: bundleId,
              deviceVmservicePort: devicePort,
              useDeviceIPAsHost: true,
              timeout: _mdnsAttemptTimeout,
              // We retry, so a missing-Local-Network-permission ToolExit on an
              // early attempt would abort a run that the later attempts (or the
              // user granting permission) could still rescue. The warning at
              // the call site names that permission explicitly. (Flutter 3.50
              // renamed this from `throwOnMissingLocalNetworkPermissionsError`
              // and stopped printing stock's own instructions on each failed
              // attempt; they now go to the verbose log.)
              throwOnError: false,
            );
        if (result?.ipAddress != null) {
          logger.printTrace(
            'mDNS resolved the VM Service on attempt $attempt '
            '(${elapsed.elapsed.inSeconds}s): ${result!.ipAddress!.address}:${result.port}',
          );
          return Uri(
            scheme: 'http',
            host: result.ipAddress!.address,
            port: result.port,
            path: authPath,
          );
        }
        // devicectl is a bonus path, not a fallback to rely on, and it spawns a
        // subprocess — so probe it once up front and then only at
        // [_devicectlProbeInterval]. Inside the same try as the mDNS query on
        // purpose: it creates a temp directory and runs `xcrun`, either of
        // which can throw (full or read-only temp, xcrun missing from PATH),
        // and losing the VM Service host must not abort a run whose app is
        // already installed and running on the TV.
        if (!probedDevicectl || elapsed.elapsed - lastDevicectlProbe >= _devicectlProbeInterval) {
          probedDevicectl = true;
          lastDevicectlProbe = elapsed.elapsed;
          final String? deviceHost = await _resolveDeviceIp(deviceId);
          // devicectl yields either a numeric address from `networkAddresses`
          // or a `*.coredevice.local` name from `potentialHostnames`. The
          // latter is registered locally by `remoted` and only exists while a
          // tunnel to that device is up — and `potentialHostnames` stays
          // populated on a LAN-paired Apple TV whose `tunnelState` is
          // `disconnected`, where those names resolve for nobody on the
          // machine. Returning one unchecked would hand back a URI nothing can
          // dial and short-circuit the whole retry budget below on the first
          // failed mDNS attempt, which is the silent-dead-hot-reload this
          // method exists to prevent. A numeric address costs nothing to
          // confirm; a name that does not resolve is discarded so the loop can
          // keep waiting for Bonjour.
          if (deviceHost != null && await _hostResolves(deviceHost)) {
            logger.printTrace('Resolved device host via devicectl: $deviceHost');
            return deviceUri.replace(host: deviceHost);
          } else if (deviceHost != null) {
            logger.printTrace(
              'devicectl offered host "$deviceHost", but it does not resolve '
              '(the CoreDevice tunnel is likely down) — ignoring it.',
            );
          }
        }
      } on Object catch (e) {
        logger.printTrace('mDNS lookup attempt $attempt failed: $e');
      }

      // Pace the loop against the attempt window rather than assuming the query
      // consumed it. `queryForLaunch` can return in milliseconds — most
      // importantly when macOS denies Local Network access, where the socket
      // error is caught and turned into an empty result at once. Without this
      // the loop would spin for the whole budget, and since that same path
      // prints the multi-line permission instructions on every call, it would
      // bury the give-up message under thousands of copies of another one.
      final Duration spent = elapsed.elapsed - attemptStarted;
      final Duration remaining = budget - elapsed.elapsed;
      if (spent < _mdnsAttemptTimeout && remaining > Duration.zero) {
        final Duration pause = _mdnsAttemptTimeout - spent;
        await Future<void>.delayed(pause < remaining ? pause : remaining);
      }
    }

    logger.printTrace(
      'No reachable VM Service host after $attempt attempt(s) in '
      '${elapsed.elapsed.inSeconds}s.',
    );
    return null;
  }

  /// Whether [host] resolves on this machine.
  ///
  /// A numeric address short-circuits inside `lookup` without touching the
  /// resolver, so this is only a real query for the `*.coredevice.local` names
  /// devicectl reports — exactly the ones that go stale when the CoreDevice
  /// tunnel drops.
  Future<bool> _hostResolves(String host) async {
    try {
      final List<InternetAddress> addresses = await InternetAddress.lookup(
        host,
      ).timeout(const Duration(seconds: 2));
      return addresses.isNotEmpty;
    } on Object {
      return false;
    }
  }

  Future<String?> _resolveDeviceIp(String deviceId) async {
    final Directory tmp = globals.fs.systemTempDirectory.createTempSync('devicectl_ip.');
    try {
      final File out = tmp.childFile('device.json');
      final RunResult r = await globals.processUtils.run(<String>[
        'xcrun',
        'devicectl',
        'list',
        'devices',
        '--json-output',
        out.path,
      ]);
      if (r.exitCode != 0 || !out.existsSync()) {
        return null;
      }
      try {
        final dynamic decoded = jsonDecode(out.readAsStringSync());
        final dynamic devices = (decoded is Map && decoded['result'] is Map)
            ? (decoded['result'] as Map)['devices']
            : null;
        if (devices is! List) {
          return null;
        }
        for (final Object? d in devices) {
          if (d is! Map) {
            continue;
          }
          final dynamic hp = d['hardwareProperties'];
          final dynamic identifier = d['identifier'];
          if (identifier != deviceId) {
            continue;
          }
          final dynamic conn = d['connectionProperties'];
          if (conn is Map) {
            // Prefer numeric IPv4 from networkAddresses if present.
            final dynamic netAddrs = conn['networkAddresses'];
            if (netAddrs is List) {
              for (final Object? a in netAddrs) {
                if (a is String && RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(a)) {
                  return a;
                }
              }
            }
            // devicectl exposes mDNS-resolvable hostnames like
            // "Bedroom.coredevice.local" under potentialHostnames. Pick the
            // shortest (friendliest) one — the udid-based hostname is also
            // valid but less readable.
            final dynamic hostnames = conn['potentialHostnames'];
            if (hostnames is List) {
              String? best;
              for (final Object? h in hostnames) {
                if (h is! String) {
                  continue;
                }
                if (!h.endsWith('.coredevice.local')) {
                  continue;
                }
                if (best == null || h.length < best.length) {
                  best = h;
                }
              }
              if (best != null) {
                return best;
              }
            }
            // localHostnames as a last resort.
            final dynamic addrs = conn['localHostnames'];
            if (addrs is List && addrs.isNotEmpty) {
              for (final Object? h in addrs) {
                if (h is String && h.endsWith('.local')) {
                  return h;
                }
              }
            }
          }
          if (hp is Map && hp['address'] is String) {
            return hp['address'] as String;
          }
        }
      } on FormatException {
        return null;
      }
      return null;
    } finally {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        /* ignore */
      }
    }
  }

  /// Polls `devicectl device info processes` until a process whose executable
  /// lives inside a bundle matching [bundleId] appears, returning its pid.
  /// Needed after `--start-stopped` so we can hand the pid to lldb.
  ///
  /// [installUrl] is the `file://...Runner.app` path returned by
  /// [_waitForAppRegistration]. When supplied we skip the otherwise
  /// redundant `devicectl info apps` round-trip and go straight to the
  /// process listing — saves ~300–500 ms per debug launch.
  Future<int?> _findAppPid(
    String deviceId,
    String bundleId, {
    String? installUrl,
    Duration timeout = const Duration(seconds: 15),
    Duration pollInterval = const Duration(milliseconds: 200),
  }) async {
    if (installUrl == null) {
      // Fallback path used when the caller doesn't already know the install
      // URL. Look it up via `devicectl info apps`.
      final Directory tmp = globals.fs.systemTempDirectory.createTempSync('devicectl_url.');
      try {
        final File out = tmp.childFile('apps.json');
        final RunResult r = await globals.processUtils.run(<String>[
          'xcrun',
          'devicectl',
          'device',
          'info',
          'apps',
          '--device',
          deviceId,
          '--json-output',
          out.path,
        ]);
        if (r.exitCode == 0 && out.existsSync()) {
          try {
            final dynamic decoded = jsonDecode(out.readAsStringSync());
            final dynamic apps = (decoded is Map && decoded['result'] is Map)
                ? (decoded['result'] as Map)['apps']
                : null;
            if (apps is List) {
              for (final Object? a in apps) {
                if (a is Map && a['bundleIdentifier'] == bundleId) {
                  final dynamic u = a['url'];
                  if (u is String) {
                    installUrl = u;
                  }
                  break;
                }
              }
            }
          } on FormatException {
            /* ignore */
          }
        }
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } on FileSystemException {
          /* ignore */
        }
      }
    }
    if (installUrl == null) {
      return null;
    }

    final sw = Stopwatch()..start();
    final Directory tmp = globals.fs.systemTempDirectory.createTempSync('devicectl_ps.');
    try {
      while (sw.elapsed < timeout) {
        final File out = tmp.childFile('ps.json');
        if (out.existsSync()) {
          out.deleteSync();
        }
        final RunResult r = await globals.processUtils.run(<String>[
          'xcrun',
          'devicectl',
          'device',
          'info',
          'processes',
          '--device',
          deviceId,
          '--json-output',
          out.path,
        ]);
        if (r.exitCode == 0 && out.existsSync()) {
          try {
            final dynamic decoded = jsonDecode(out.readAsStringSync());
            final dynamic procs = (decoded is Map && decoded['result'] is Map)
                ? (decoded['result'] as Map)['runningProcesses']
                : null;
            if (procs is List) {
              for (final Object? p in procs) {
                if (p is Map) {
                  final dynamic exe = p['executable'];
                  final dynamic pid = p['processIdentifier'];
                  if (exe is String &&
                      pid is int &&
                      exe.contains(installUrl.replaceFirst('file://', ''))) {
                    return pid;
                  }
                }
              }
            }
          } on FormatException {
            /* ignore */
          }
        }
        await Future<void>.delayed(pollInterval);
      }
      return null;
    } finally {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        /* ignore */
      }
    }
  }

  /// Polls `devicectl device info apps` until the given bundle ID shows up
  /// or the timeout expires. After `devicectl device install app` returns
  /// successfully, the app is copied to the device but LaunchServices still
  /// has to index it — during that gap, `devicectl process launch` fails
  /// spuriously with "application is not installed".
  ///
  /// On success returns the install URL (e.g. `file:///private/var/...
  /// /Applications/.../Runner.app`). The caller forwards this to
  /// [_findAppPid] so we don't have to query `info apps` a second time
  /// just to translate the bundle id back into a path.
  ///
  /// LaunchServices typically indexes within 200–400 ms, so a 200 ms
  /// poll captures the registration on the first or second poll while
  /// adding negligible cost (~50 ms per `info apps` call).
  Future<String?> _waitForAppRegistration(
    String deviceId,
    String bundleId, {
    Duration timeout = const Duration(seconds: 15),
    Duration pollInterval = const Duration(milliseconds: 200),
  }) async {
    final sw = Stopwatch()..start();
    var attempts = 0;
    final Directory tmp = globals.fs.systemTempDirectory.createTempSync('devicectl_apps.');
    try {
      while (sw.elapsed < timeout) {
        attempts++;
        final File jsonOut = tmp.childFile('apps_$attempts.json');
        final RunResult result = await globals.processUtils.run(<String>[
          'xcrun',
          'devicectl',
          'device',
          'info',
          'apps',
          '--device',
          deviceId,
          '--json-output',
          jsonOut.path,
        ]);
        String? foundUrl;
        var bodyLen = -1;
        final bool fileExists = jsonOut.existsSync();
        if (fileExists) {
          final String body = jsonOut.readAsStringSync();
          bodyLen = body.length;
          try {
            final dynamic decoded = jsonDecode(body);
            final dynamic apps = (decoded is Map && decoded['result'] is Map)
                ? (decoded['result'] as Map)['apps']
                : null;
            if (apps is List) {
              for (final Object? app in apps) {
                if (app is Map && app['bundleIdentifier'] == bundleId) {
                  final dynamic url = app['url'];
                  // Some OS versions report `url: "unknown"` while indexing
                  // is still in progress — keep polling until we get a
                  // file:// URL we can match against process executables.
                  if (url is String && url.startsWith('file://')) {
                    foundUrl = url;
                  }
                  break;
                }
              }
            }
          } on FormatException {
            // JSON not ready yet.
          }
        }
        globals.logger.printTrace(
          '  [attempt $attempts] exit=${result.exitCode} '
          'fileExists=$fileExists bodyLen=$bodyLen '
          'foundUrl=${foundUrl ?? "null"} jsonPath=${jsonOut.path}',
        );
        if (foundUrl != null) {
          return foundUrl;
        }
        await Future<void>.delayed(pollInterval);
      }
      return null;
    } finally {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Best effort cleanup; tempdir may already be gone.
      }
    }
  }

  /// Reads PRODUCT_BUNDLE_IDENTIFIER from the tvOS project.pbxproj.
  String _readBundleId(FlutterProject project) {
    final String pbxprojPath = globals.fs.path.join(
      project.directory.path,
      'tvos',
      'Runner.xcodeproj',
      'project.pbxproj',
    );
    final File file = globals.fs.file(pbxprojPath);
    if (file.existsSync()) {
      final String content = file.readAsStringSync();
      final regex = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*(.*?);');
      final Match? match = regex.firstMatch(content);
      if (match != null) {
        String? id = match.group(1)?.trim();
        if (id != null && id.length >= 2 && id.startsWith('"') && id.endsWith('"')) {
          id = id.substring(1, id.length - 1);
        }
        if (id != null && !id.contains('RunnerTests')) {
          return id;
        }
      }
    }
    return 'com.example.${project.directory.basename.replaceAll('-', '_')}';
  }

  @override
  Future<bool> stopApp(covariant ApplicationPackage? app, {String? userIdentifier}) async {
    if (app == null) {
      return false;
    }

    _logReader?.dispose();
    _logReader = null;
    _lldb?.exit();
    _lldb = null;
    unawaited(_lldbLogForwarder?.exit());
    _lldbLogForwarder = null;
    unawaited(_xcodeDebug?.exit());
    _xcodeDebug = null;

    if (isSimulator) {
      final RunResult result = await globals.processUtils.run(<String>[
        'xcrun',
        'simctl',
        'terminate',
        id,
        app.id,
      ]);
      return result.exitCode == 0;
    }

    // Physical device: terminate by bundle identifier. devicectl's terminate
    // subcommand requires a real PID, which we don't track here — fall back to
    // killing the launch console session (which unlocks the app) and consider
    // that success. A follow-up `devicectl device process launch` would replace it.
    // The log reader dispose() above already terminates the launch console.
    return true;
  }

  @override
  void clearLogs() {}

  @override
  FutureOr<DeviceLogReader> getLogReader({
    covariant ApplicationPackage? app,
    bool includePastLogs = false,
  }) {
    if (isSimulator) {
      return _logReader ??= TvosSimulatorLogReader(name);
    }
    return _logReader ??= TvosPhysicalDeviceLogReader(name);
  }

  late final _portForwarder = TvosDevicePortForwarder(logger);

  /// A simulator listens on the Mac's own ports, so there is nothing to forward.
  @override
  DevicePortForwarder get portForwarder =>
      isSimulator ? const NoOpDevicePortForwarder() : _portForwarder;

  /// How `attach` finds the app when it is not told where it is.
  ///
  /// The log of an app that already runs on an Apple TV is out of reach, so the
  /// app is found by what its Dart VM announces over Bonjour, as for an iPhone
  /// without a cable.
  @override
  VMServiceDiscoveryForAttach getVMServiceDiscoveryForAttach({
    String? appId,
    String? fuchsiaModule,
    int? filterDevicePort,
    int? expectedHostPort,
    required bool ipv6,
    required Logger logger,
  }) {
    if (isSimulator) {
      return super.getVMServiceDiscoveryForAttach(
        appId: appId,
        fuchsiaModule: fuchsiaModule,
        filterDevicePort: filterDevicePort,
        expectedHostPort: expectedHostPort,
        ipv6: ipv6,
        logger: logger,
      );
    }
    return _RelayedVMServiceDiscovery(
      MdnsVMServiceDiscoveryForAttach(
        device: this,
        appId: appId,
        deviceVmservicePort: filterDevicePort,
        useDeviceIPAsHost: true,
        // `--ipv6` is about this Mac's own address. The app listens on 0.0.0.0.
        usesIpv6: false,
      ),
      (Uri deviceUri) => relayVmService(deviceUri, hostPort: expectedHostPort),
    );
  }

  @override
  bool get supportsScreenshot => false;

  @override
  bool isSupportedForProject(FlutterProject flutterProject) {
    return flutterProject.directory.childDirectory('tvos').existsSync();
  }

  @override
  Future<void> dispose() async {
    _logReader?.dispose();
    unawaited(portForwarder.dispose());
    // dispose() runs on abnormal teardown, `flutter-tvos attach` exit, and
    // hot-restart — paths where stopApp() may not fire. If the Xcode debugger
    // fallback was active, exit it here too so the osascript automation process
    // doesn't leak and the debug session doesn't stay attached on the device.
    unawaited(_xcodeDebug?.exit());
    _xcodeDebug = null;
  }
}

/// The VM Services that [_onDevice] finds, at addresses on this Mac.
class _RelayedVMServiceDiscovery extends VMServiceDiscoveryForAttach {
  _RelayedVMServiceDiscovery(this._onDevice, this._relay);

  final VMServiceDiscoveryForAttach _onDevice;
  final Future<Uri> Function(Uri deviceUri) _relay;

  @override
  Stream<Uri> get uris => _onDevice.uris.asyncMap(_relay);
}

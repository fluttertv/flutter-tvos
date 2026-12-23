/// Platform detection and remote-control input for Flutter apps on Apple TV
/// (tvOS).
///
/// [TvOSInfo]'s queries are synchronous `dart:ffi` calls into the engine —
/// no channel, no `await`, nothing to initialise.
///
/// The remote-control half is not, and this file used to claim otherwise.
/// [TvRemoteController] listens on a platform channel the native plugin
/// writes to, and opens that channel with an asynchronous `configure`
/// handshake it retries; until native acknowledges one, nothing arrives. Call
/// [TvRemoteController.init] once at startup, before `runApp`.
///
/// ```dart
/// import 'package:flutter_tvos/flutter_tvos.dart';
///
/// if (TvOSInfo.isTvOS) {
///   print('Running on tvOS ${TvOSInfo.tvOSVersion}');
///   print('Device: ${TvOSInfo.deviceModel} (${TvOSInfo.machineId})');
///   print('Simulator: ${TvOSInfo.isSimulator}');
///   print('Resolution: ${TvOSInfo.displayResolution}');
/// }
/// ```
library flutter_tvos;

export 'src/tvos_info.dart';
export 'src/tvos_ffi_bindings.dart' show TvOSNativeBindings;
export 'src/platform_extension.dart'
    show FlutterTvosPlatform, FlutterTvosPlatformExt;
export 'src/rcu/tv_remote_controller.dart'
    show
        SwipeListener,
        TvKeyOrigin,
        TvKeyRelease,
        TvKeyReleaseListener,
        TvKeySource,
        TvRemoteCapabilities,
        TvRemoteConfig,
        TvRemoteController,
        TvRemoteTouchEvent,
        TvRemoteTouchListener,
        TvRemoteTouchPhase;
export 'src/rcu/swipe_detector.dart' show SwipeEvent;
export 'src/rcu/tv_direction.dart' show SwipeDirection, TvDirection;
export 'src/rcu/tv_key_filter.dart' show TvKeyFilter;
export 'src/rcu/tv_keys.dart' show TvKeys;
export 'src/focus/tvos_follow_focus_cursor.dart' show TvOSFollowFocusCursor;
export 'src/tvos_title_safe.dart'
    show TvOSRemoveTitleSafePadding, kTvOSTitleSafeInsets;

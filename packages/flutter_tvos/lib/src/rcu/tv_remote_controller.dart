// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart'
    show ErrorDescription, FlutterError, FlutterErrorDetails, visibleForTesting;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MissingPluginException, PlatformException;

import '../platform_extension.dart' show FlutterTvosPlatform;
import 'swipe_detector.dart';
import 'tv_remote_channels.dart';
import 'tv_remote_protocol.dart';

/// Runtime configuration for [TvRemoteController].
///
/// All tuning is shipped to the native plugin when [config] is assigned
/// (and once at [init]) via the `configure` method on the
/// [TvRemoteChannels.button] channel. Mutations take effect on the next
/// input event. Before [TvRemoteController.init] runs, `config` is stored
/// locally and pushed once during initialization. On iOS / Android `config`
/// is a no-op.
class TvRemoteConfig {
  const TvRemoteConfig({
    this.shortSwipeThreshold = 0.3,
    this.fastSwipeThreshold = 0.5,
    this.dpadDeadZone = 0.5,
    this.continuousSwipeMoveThreshold = 3,
    this.keyRepeatInitialDelay = const Duration(milliseconds: 400),
    this.keyRepeatInterval = const Duration(milliseconds: 80),
  })  : assert(shortSwipeThreshold > 0, 'shortSwipeThreshold must be positive'),
        assert(fastSwipeThreshold >= shortSwipeThreshold,
            'fastSwipeThreshold must be >= shortSwipeThreshold'),
        assert(dpadDeadZone > 0,
            'dpadDeadZone must be positive (use a value > 1.0 to disable bias)'),
        assert(continuousSwipeMoveThreshold >= 1,
            'continuousSwipeMoveThreshold must be at least 1');

  /// Accumulated delta that triggers a single arrow-key emit from a
  /// discrete swipe gesture (as seen by [TvRemoteController.addRawListener]).
  /// The native continuous-swipe detector uses its own threshold —
  /// see [continuousSwipeMoveThreshold].
  final double shortSwipeThreshold;

  /// Single-move delta above which the swipe is "fast". Consumers of
  /// [TvRemoteController.addRawListener] may use this to accelerate their
  /// own scrolling.
  final double fastSwipeThreshold;

  /// D-pad axis magnitude threshold used natively to bias a Siri Remote
  /// touchpad click toward an arrow key. Set to a value > 1.0 to disable
  /// the bias entirely.
  final double dpadDeadZone;

  /// Number of consecutive same-direction touchpad `move` events required
  /// natively before continuous-swipe auto-repeat engages.
  final int continuousSwipeMoveThreshold;

  /// Delay from the initial keydown to the first auto-repeated keydown
  /// on a held arrow/page button. Applied to the native `NSTimer`.
  final Duration keyRepeatInitialDelay;

  /// Interval between auto-repeated keydown events while the key is held.
  final Duration keyRepeatInterval;

  /// Serialize to the method-channel payload expected by the native
  /// plugin's `configure` method. Keys are the wire-format strings
  /// defined in [TvRemoteProtocol]; the native plugin reads exactly
  /// these names.
  Map<String, dynamic> toMap() => <String, dynamic>{
        TvRemoteProtocol.cfgShortSwipeThreshold: shortSwipeThreshold,
        TvRemoteProtocol.cfgFastSwipeThreshold: fastSwipeThreshold,
        TvRemoteProtocol.cfgDpadDeadZone: dpadDeadZone,
        TvRemoteProtocol.cfgContinuousSwipeMoveThreshold:
            continuousSwipeMoveThreshold,
        TvRemoteProtocol.cfgKeyRepeatInitialDelayMs:
            keyRepeatInitialDelay.inMilliseconds,
        TvRemoteProtocol.cfgKeyRepeatIntervalMs:
            keyRepeatInterval.inMilliseconds,
      };
}

/// A single raw touch event from the Siri Remote touchpad, exposed for
/// advanced consumers via [TvRemoteController.addRawListener].
class TvRemoteTouchEvent {
  const TvRemoteTouchEvent({
    required this.phase,
    required this.x,
    required this.y,
  });

  final TvRemoteTouchPhase phase;

  /// Normalized x in `[-1.0, 1.0]` (0 = view center, ±1 = edge).
  final double x;

  /// Normalized y in `[-1.0, 1.0]`.
  final double y;

  @override
  String toString() => 'TvRemoteTouchEvent($phase, ${x.toStringAsFixed(2)}, '
      '${y.toStringAsFixed(2)})';
}

/// Phase of a [TvRemoteTouchEvent]. Mirrors the native channel protocol.
enum TvRemoteTouchPhase {
  /// Finger placed on touchpad.
  started,

  /// Finger moving on touchpad.
  move,

  /// Finger lifted normally.
  ended,

  /// Gesture cancelled by the system.
  cancelled,

  /// D-pad position update from `GCMicroGamepad` (not an actual touch).
  loc,

  /// Physical click of the Siri Remote (touchpad pressed in).
  clickStart,

  /// Physical click released.
  clickEnd,
}

/// Where a key the native plugin synthesised came from.
///
/// Two of these produce the very same arrow keys — a swipe across the touch
/// surface, and a click of the clickpad biased off-centre — and telling those
/// apart is what this is for: a light touch should not change channel where a
/// deliberate click should. Read it with [TvRemoteController.sourceOf] from
/// inside a key handler.
enum TvKeySource {
  /// A swipe across the touch surface. Reported when auto-repeat engages,
  /// which takes [TvRemoteConfig.continuousSwipeMoveThreshold] consecutive
  /// moves in the same direction.
  swipe,

  /// A click of the touch surface, pressed in.
  click,

  /// A physical button: the outer ring, Menu, or Play/Pause.
  press,

  /// Not the remote at all — Siri, Control Centre or the Now Playing
  /// controls, which arrive natively as `MPRemoteCommand`.
  media,
}

/// Signature for raw touch event listeners.
typedef TvRemoteTouchListener = void Function(TvRemoteTouchEvent event);

/// Signature for aggregated swipe-event listeners. Receives a
/// [SwipeEvent] each time accumulated touchpad motion crosses
/// `shortSwipeThreshold` from [TvRemoteConfig]. Independent from
/// [TvRemoteTouchListener] — both fire in parallel for the same gesture.
typedef SwipeListener = void Function(SwipeEvent event);

/// Dart-side companion to the native `FlutterTvRemotePlugin`.
///
/// The native plugin owns all keyboard-event generation: arrow/page
/// button presses, continuous-swipe auto-repeat, and the Select-click
/// directional bias are emitted directly to `flutter/keyevent`. This
/// controller only:
///
///   - ships tuning values ([TvRemoteConfig]) to native;
///   - fan-outs raw touchpad events to [addRawListener] consumers
///     (video scrubbers, custom swipe zones).
///
/// Initialize once at app startup with `TvRemoteController.instance.init()`
/// before registering listeners or relying on remote input. This keeps
/// initialization order explicit and easy to debug.
class TvRemoteController {
  TvRemoteController._();

  /// Process-wide singleton.
  static final TvRemoteController instance = TvRemoteController._();

  @visibleForTesting
  static bool debugForceTvosForTesting = false;

  TvRemoteConfig _config = const TvRemoteConfig();

  /// Current tuning. Assigning a new value ships it to the native plugin.
  TvRemoteConfig get config => _config;
  set config(TvRemoteConfig next) {
    _config = next;
    _cachedSwipe = null;
    if (_initialized) {
      _pushConfig();
    }
  }

  /// Swipe detector that drives [addSwipeListener] consumers and keeps
  /// the raw-listener-facing aggregation state in sync. Lazily rebuilt
  /// when thresholds change. Native runs its own detector for arrow-key
  /// auto-repeat — those are unrelated layers.
  SwipeDetector get _swipe {
    _cachedSwipe ??= SwipeDetector(
      shortThreshold: _config.shortSwipeThreshold,
      fastThreshold: _config.fastSwipeThreshold,
    );
    return _cachedSwipe!;
  }

  SwipeDetector? _cachedSwipe;
  final _rawListeners = <TvRemoteTouchListener>[];
  final _swipeListeners = <SwipeListener>[];

  /// What produced each key the native plugin currently holds down, keyed on
  /// [LogicalKeyboardKey.keyId].
  ///
  /// Native announces the source immediately before the key itself, so the
  /// entry is already here by the time `Focus.onKeyEvent` runs. It stands
  /// through auto-repeat — a repeat announces nothing — and is dropped on the
  /// up. Keys from anywhere else, a Bluetooth keyboard or a `sendKey:` call,
  /// never appear here at all.
  final _keySources = <int, TvKeySource>{};
  bool _initialized = false;

  /// Bumped on every [_pushConfig] (and [debugReset]) so an in-flight retry
  /// loop from a superseded config can detect it is stale and bail out.
  int _configPushGeneration = 0;

  /// Wire up channel handlers. Idempotent — subsequent calls are no-ops.
  /// Does nothing if not running on tvOS.
  void init() {
    if (!FlutterTvosPlatform.isTvos && !debugForceTvosForTesting) {
      return;
    }
    _attachChannelHandlers();
  }

  /// Test-only variant that skips the tvOS platform check.
  @visibleForTesting
  void debugInit() => _attachChannelHandlers();

  /// Test-only reset — detaches handlers and clears accumulated state.
  @visibleForTesting
  void debugReset() {
    TvRemoteChannels.touches.setMessageHandler(null);
    _rawListeners.clear();
    _swipeListeners.clear();
    _cachedSwipe?.onEnd();
    _cachedSwipe = null;
    _keySources.clear();
    _config = const TvRemoteConfig();
    _initialized = false;
    // Invalidate any in-flight retry loop from a previous test.
    _configPushGeneration++;
  }

  void _attachChannelHandlers() {
    if (_initialized) {
      return;
    }
    TvRemoteChannels.touches.setMessageHandler(_onTouchMessage);
    _initialized = true;
    _pushConfig();
  }

  void _pushConfig() {
    final int generation = ++_configPushGeneration;
    unawaited(_pushConfigWithRetry(generation));
  }

  /// Ships the current [_config] to the native plugin, retrying until it is
  /// acknowledged or [generation] is superseded.
  ///
  /// The native side only starts forwarding touch events once it has received
  /// a `configure` call (it sets `frameworkReadyForTouches = YES` then). At
  /// app startup there is a race: [init] may push the config before the native
  /// `FlutterTvRemotePlugin` has registered its method-call handler, so the
  /// first invocation throws `MissingPluginException` and the handshake is
  /// lost — the touchpad then appears dead even though everything compiled.
  /// Retrying closes that window. Once native is reachable the call succeeds
  /// on the next attempt; on iOS / Android / a test binding without the plugin
  /// it simply retries harmlessly until the generation is bumped (config
  /// reassigned, or [debugReset]) or the attempt budget is exhausted — the
  /// native side holds defaults that match [TvRemoteConfig], so apps that
  /// never touch `config` behave identically.
  Future<void> _pushConfigWithRetry(int generation) async {
    const Duration retryDelay = Duration(milliseconds: 100);
    const int maxAttempts = 50;
    Object? lastError;
    StackTrace? lastStack;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      if (generation != _configPushGeneration || !_initialized) {
        return;
      }
      try {
        await TvRemoteChannels.button.invokeMethod<void>(
          TvRemoteProtocol.methodConfigure,
          _config.toMap(),
        );
        return;
      } on MissingPluginException catch (error, stack) {
        // The handshake race this loop exists for: native
        // `FlutterTvRemotePlugin` hasn't registered its handler yet. Retry.
        lastError = error;
        lastStack = stack;
        await Future<void>.delayed(retryDelay);
      } on PlatformException catch (error, stack) {
        // Native is reachable but rejected the call (e.g. handler registered
        // mid-startup). Retry in case it is transient. Any other error type
        // (e.g. a serialization bug in _config.toMap()) is deliberately NOT
        // caught — it propagates as an async error rather than being silently
        // retried 50× and dropped indistinguishably from the race.
        lastError = error;
        lastStack = stack;
        await Future<void>.delayed(retryDelay);
      }
    }
    // Budget exhausted and the push is still current — the touchpad will run on
    // native default tuning and never receive our overrides. Surface it instead
    // of giving up silently (the rest of this class reports via reportError).
    if (generation == _configPushGeneration && _initialized) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: lastError ??
            StateError('TV remote configure handshake was never acknowledged'),
        stack: lastStack,
        library: 'flutter_tvos',
        context: ErrorDescription(
          'while configuring the TV remote touchpad: the native `configure` '
          'handshake was not acknowledged after $maxAttempts attempts '
          '${retryDelay.inMilliseconds} ms apart. The touchpad will use native '
          'default tuning; custom TvRemoteConfig values were not applied.',
        ),
      ));
    }
  }

  /// Register a listener that receives every raw touchpad event.
  void addRawListener(TvRemoteTouchListener listener) {
    _rawListeners.add(listener);
  }

  /// Remove a previously-added listener. No-op if [listener] wasn't added.
  void removeRawListener(TvRemoteTouchListener listener) {
    _rawListeners.remove(listener);
  }

  /// Register a listener that receives aggregated [SwipeEvent]s.
  ///
  /// Fires when the touchpad delta crosses
  /// [TvRemoteConfig.shortSwipeThreshold] in a dominant cardinal
  /// direction. Independent from [addRawListener] — both fire in
  /// parallel for the same gesture; raw listeners get every move,
  /// swipe listeners get aggregated direction + magnitude + isFast.
  ///
  /// Use this for high-level gesture handling (video scrub, custom
  /// swipe zones) where focus-navigation arrow keys aren't enough.
  void addSwipeListener(SwipeListener listener) {
    _swipeListeners.add(listener);
  }

  /// Remove a previously-added swipe listener. No-op if not registered.
  void removeSwipeListener(SwipeListener listener) {
    _swipeListeners.remove(listener);
  }

  /// What produced [key], or null if this plugin did not announce it or it is
  /// no longer held.
  ///
  /// Ask from inside a key handler — `Focus.onKeyEvent`, a `Shortcuts`
  /// callback, a `KeyboardListener` — where the answer tells a swiped arrow
  /// from a clicked one:
  ///
  /// ```dart
  /// if (TvRemoteController.instance.sourceOf(event.logicalKey) ==
  ///     TvKeySource.swipe) {
  ///   return KeyEventResult.ignored; // a light touch: leave the channel be
  /// }
  /// ```
  ///
  /// The answer also holds for a `KeyRepeatEvent`: native announces nothing on
  /// a repeat, and the entry the original down left behind still stands.
  /// Reading does not consume it, so two handlers may ask about the same key.
  ///
  /// Null means "cannot say", not "not a swipe". An external keyboard's arrow
  /// never passed through this plugin, and a source named by a newer engine
  /// than this package knows cannot honestly be reported as one it does know.
  /// Decide what a screen does with that explicitly rather than treating it as
  /// any particular source.
  TvKeySource? sourceOf(LogicalKeyboardKey key) => _keySources[key.keyId];

  /// Test-only: stand in for native and announce that [key] came from
  /// [source], or that it was released when [source] is null.
  ///
  /// This exists so an app's own tests can cover the branch they wrote —
  /// "ignore an arrow that came from a swipe" — without crafting a message in
  /// a wire format that is internal to this package and free to change.
  /// Pair it with [debugReset] in `tearDown`, since what it records outlives
  /// a single test otherwise.
  ///
  /// ```dart
  /// TvRemoteController.instance.debugInit();
  /// TvRemoteController.instance
  ///     .debugAnnounceKeySource(LogicalKeyboardKey.arrowRight,
  ///         TvKeySource.swipe);
  /// await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  /// ```
  @visibleForTesting
  void debugAnnounceKeySource(LogicalKeyboardKey key, TvKeySource? source) {
    if (source == null) {
      _keySources.remove(key.keyId);
      return;
    }
    _keySources[key.keyId] = source;
  }

  Future<dynamic> _onTouchMessage(dynamic message) async {
    if (message is! Map) {
      return null;
    }
    final typeStr = message['type'];
    if (typeStr == TvRemoteProtocol.messageTypeKey) {
      // Not a touch. It carries no coordinates, so delivering it as one would
      // push a phantom event at (0, 0) through every raw listener and into the
      // swipe detector. Handled above the phase parse so it cannot reach
      // either.
      _onKeyProvenance(message);
      return null;
    }
    final x = (message['x'] as num?)?.toDouble() ?? 0.0;
    final y = (message['y'] as num?)?.toDouble() ?? 0.0;

    final phase = _phaseFromString(typeStr);
    if (phase == null) {
      return null;
    }

    if (_rawListeners.isNotEmpty) {
      final event = TvRemoteTouchEvent(phase: phase, x: x, y: y);
      // Iterate over a snapshot — a listener that calls addRawListener /
      // removeRawListener during delivery would otherwise throw
      // ConcurrentModificationError. Wrap each call in try/catch so one
      // bad listener cannot poison the rest.
      for (final listener in List.of(_rawListeners)) {
        try {
          listener(event);
        } catch (error, stack) {
          FlutterError.reportError(FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'flutter_tvos',
            context: ErrorDescription('while dispatching a raw touch event'),
          ));
        }
      }
    }

    // Drive the swipe detector. Native runs its own detector for arrow-
    // key auto-repeat; this one is for high-level [SwipeEvent] consumers
    // (video scrub, custom gesture zones).
    switch (phase) {
      case TvRemoteTouchPhase.started:
        _swipe.onStart(x, y);
        break;
      case TvRemoteTouchPhase.move:
        final swipe = _swipe.onMove(x, y);
        if (swipe != null) {
          _dispatchSwipe(swipe);
        }
        break;
      case TvRemoteTouchPhase.ended:
      case TvRemoteTouchPhase.cancelled:
        _swipe.onEnd();
        break;
      case TvRemoteTouchPhase.loc:
      case TvRemoteTouchPhase.clickStart:
      case TvRemoteTouchPhase.clickEnd:
        // Native handles keyboard emission for these phases.
        break;
    }
    return null;
  }

  /// Record, or forget, where a key came from.
  ///
  /// Native sends this immediately *before* the key on a down — after it would
  /// be useless, `Focus.onKeyEvent` having already run — and again on the
  /// matching up, with `down: false` and no source.
  void _onKeyProvenance(Map<dynamic, dynamic> message) {
    final logical = message['logical'];
    if (logical is! int) {
      // Nothing to key the entry on. Guessing which key was meant could
      // attribute this source to whatever happens to be held, so the whole
      // message goes: a malformed announcement must change nothing.
      return;
    }
    if (message['down'] != true) {
      _keySources.remove(logical);
      return;
    }
    final source = _keySourceFromString(message['source']);
    if (source == null) {
      // A source this version of the package does not know. Leaving the
      // previous entry would answer the next question with a stale source,
      // and a confident wrong answer is worse here than none.
      _keySources.remove(logical);
      return;
    }
    _keySources[logical] = source;
  }

  void _dispatchSwipe(SwipeEvent event) {
    if (_swipeListeners.isEmpty) {
      return;
    }
    // Iterate over a snapshot — see _onTouchMessage for rationale.
    // Wrap each listener in try/catch so one bad subscriber cannot
    // poison the rest.
    for (final listener in List.of(_swipeListeners)) {
      try {
        listener(event);
      } catch (error, stack) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'flutter_tvos',
          context: ErrorDescription('while dispatching a swipe event'),
        ));
      }
    }
  }
}

TvKeySource? _keySourceFromString(dynamic source) {
  if (source is! String) return null;
  switch (source) {
    case TvRemoteProtocol.keySourceSwipe:
      return TvKeySource.swipe;
    case TvRemoteProtocol.keySourceClick:
      return TvKeySource.click;
    case TvRemoteProtocol.keySourcePress:
      return TvKeySource.press;
    case TvRemoteProtocol.keySourceMedia:
      return TvKeySource.media;
  }
  return null;
}

TvRemoteTouchPhase? _phaseFromString(dynamic type) {
  if (type is! String) return null;
  switch (type) {
    case TvRemoteProtocol.phaseStarted:
      return TvRemoteTouchPhase.started;
    case TvRemoteProtocol.phaseMove:
      return TvRemoteTouchPhase.move;
    case TvRemoteProtocol.phaseEnded:
      return TvRemoteTouchPhase.ended;
    case TvRemoteProtocol.phaseCancelled:
      return TvRemoteTouchPhase.cancelled;
    case TvRemoteProtocol.phaseLoc:
      return TvRemoteTouchPhase.loc;
    case TvRemoteProtocol.phaseClickStart:
      return TvRemoteTouchPhase.clickStart;
    case TvRemoteProtocol.phaseClickEnd:
      return TvRemoteTouchPhase.clickEnd;
  }
  return null;
}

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
  ///
  /// Not guaranteed to arrive. When the view controller goes away mid-gesture
  /// the plugin releases the keys it was holding but ends no touch, so a
  /// listener keeping state of its own should reset it on detach rather than
  /// wait for an end that is not coming.
  ended,

  /// Gesture cancelled by the system.
  cancelled,

  /// D-pad position update from `GCMicroGamepad` (not an actual touch).
  loc,

  /// Physical click of the Siri Remote (touchpad pressed in).
  ///
  /// Carries no position: `x` and `y` are zero. Track the last [move] if you
  /// need to know where the pad was pressed.
  ///
  /// Sent *after* the key it brackets, which is the opposite order from the
  /// provenance announcement — this is the opening bracket of a press, and a
  /// hold is timed from it, so it follows the key rather than preceding it.
  /// Like [ended], it is not guaranteed a closing [clickEnd]: a detach
  /// mid-click releases the key without sending one.
  clickStart,

  /// Physical click released.
  ///
  /// Carries no position, as [clickStart] does not.
  clickEnd,
}

/// Where a key the native plugin synthesised came from.
///
/// Two of these produce the very same arrow keys — a swipe across the touch
/// surface, and a click of the clickpad biased off-centre — and telling those
/// apart is what this is for: a light touch should not change channel where a
/// deliberate click should. Read it with [TvRemoteController.sourceOf] from
/// inside a key handler.
///
/// A class and not an enum because the set is open. These names arrive decoded
/// off a wire the native plugin writes, and that plugin ships inside the
/// engine, which is versioned separately from this package: an app can be
/// running an engine that names a source this package has never heard of.
/// Anything this package's own code mints — [TvRemoteTouchPhase], say — is
/// closed, and stays an enum.
///
/// `final` and a private constructor together are what make that survivable:
/// nothing outside can implement this, so a later version can add a member
/// without it being a breaking change.
final class TvKeySource {
  const TvKeySource._(this.name);

  /// A swipe across the touch surface. Reported when auto-repeat engages,
  /// which takes [TvRemoteConfig.continuousSwipeMoveThreshold] consecutive
  /// moves in the same direction.
  static const TvKeySource swipe =
      TvKeySource._(TvRemoteProtocol.keySourceSwipe);

  /// A click of the touch surface, pressed in.
  ///
  /// Usually `enter` — but a click biased off-centre arrives as an **arrow**
  /// rather than as Select, which is exactly why a click and a swipe collide.
  /// Horizontally only: the bias compares the attached game controller d-pad's
  /// last horizontal position against [TvRemoteConfig.dpadDeadZone], and has
  /// no vertical equivalent, so a click is never `arrowUp` or `arrowDown`.
  ///
  /// The clickpad press and the physical Select button are indistinguishable:
  /// both are this source, both are `enter`. [TvKeyOrigin.touchInFlight] is
  /// the only thing that separates them.
  ///
  /// A game controller's primary button arrives as the same press and so reads
  /// as a click too. [TvKeyOrigin.touchInFlight] is what separates them.
  static const TvKeySource click =
      TvKeySource._(TvRemoteProtocol.keySourceClick);

  /// A physical button rather than a surface.
  ///
  /// The outer ring's arrows, the page buttons, Play/Pause, and Menu. A game
  /// controller's Menu or B button arrives as `UIPressTypeMenu` too and so
  /// carries this source as well.
  ///
  /// Not a hardware keyboard. A keyboard's keys reach the framework through
  /// the engine's own keyboard path, never through this plugin, so they carry
  /// no source at all and [TvRemoteController.sourceOf] answers null for
  /// them.
  static const TvKeySource press =
      TvKeySource._(TvRemoteProtocol.keySourcePress);

  /// Not the remote at all — Siri, Control Centre or the Now Playing
  /// controls, which arrive natively as `MPRemoteCommand`.
  static const TvKeySource media =
      TvKeySource._(TvRemoteProtocol.keySourceMedia);

  /// Every source this version of the package knows.
  ///
  /// Not every source there is: a newer engine can name one that is not here,
  /// and [TvRemoteController.sourceOf] answers null for it. See
  /// [TvKeyOrigin.source].
  static const List<TvKeySource> values = <TvKeySource>[
    swipe,
    click,
    press,
    media
  ];

  /// The name this source travels under, which is also what it prints as.
  final String name;

  /// The source [wireName] names, or null if this version does not know it.
  ///
  /// Returns the canonical instance, so a value decoded at runtime compares
  /// equal to the constant an app wrote down. Equality is defined over [name]
  /// as well, so that holds even if the canonicalisation is ever bypassed —
  /// without it, a `const` test value and the same value built from a channel
  /// string would compare differently, and a test would pass while production
  /// failed.
  static TvKeySource? _fromWire(Object? wireName) {
    if (wireName is! String) {
      return null;
    }
    for (final TvKeySource candidate in values) {
      if (candidate.name == wireName) {
        return candidate;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is TvKeySource && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'TvKeySource.$name';
}

/// What produced a key: where it came from, and whether a finger was on the
/// remote's surface when it was made.
///
/// Read it with [TvRemoteController.originOf]. [TvRemoteController.sourceOf]
/// is the common half of this and answers the same question as [source].
final class TvKeyOrigin {
  /// Both halves of what native reported. Either may be null, and they mean
  /// different things when they are — see each.
  const TvKeyOrigin({required this.source, required this.touchInFlight});

  /// Where the key came from, or null when native named a source this version
  /// of the package does not know.
  ///
  /// Null here does not mean "no source": it means this package cannot name
  /// it. [touchInFlight] is still answerable in that case, which is the point
  /// of having both — an app can still tell a finger from a button under an
  /// engine newer than itself.
  final TvKeySource? source;

  /// Whether a touch was in flight on the remote's surface when the key was
  /// made — null when native said nothing, or said something this version
  /// does not recognise.
  ///
  /// This is the only thing that separates a press of the touch surface from a
  /// game controller's primary button: both arrive as the same key with
  /// [TvKeySource.click], and only the first has a finger on a surface.
  ///
  /// It is a snapshot of the surface, not a claim about the source. Native
  /// reads one flag — "is a finger on the pad right now" — and reports it for
  /// every key whatever produced it. So it does **not** follow from the
  /// source, in either direction:
  ///
  ///  * a [TvKeySource.press] or [TvKeySource.media] key can be true. Pressing
  ///    the outer ring, Play/Pause or Menu with a thumb resting on the
  ///    clickpad — the ordinary way to hold a Siri Remote — reports a touch in
  ///    flight, because there is one.
  ///  * a [TvKeySource.swipe] key can be false, if the touch that started the
  ///    gesture was never seen: a view attached mid-drag receives the moves
  ///    without the `started` that sets the flag.
  ///
  /// Read it as "a finger was on the pad when this key was minted", which is
  /// all native measures. For a clickpad click that is the same question as
  /// "did this come off the surface", which is where the field earns its
  /// place.
  final bool? touchInFlight;

  @override
  bool operator ==(Object other) =>
      other is TvKeyOrigin &&
      other.source == source &&
      other.touchInFlight == touchInFlight;

  @override
  int get hashCode => Object.hash(source, touchInFlight);

  @override
  String toString() =>
      'TvKeyOrigin(source: $source, touchInFlight: $touchInFlight)';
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
/// controller:
///
///   - ships tuning values ([TvRemoteConfig]) to native, and reports it when
///     native never acknowledges them;
///   - fans out raw touchpad events to [addRawListener] consumers
///     (video scrubbers, custom swipe zones);
///   - aggregates those into swipes for [addSwipeListener];
///   - records where each synthesised key came from, for [sourceOf] and
///     [originOf].
///
/// Three gestures produce no key at all, which is worth knowing before
/// building on key events alone. A tap — touch and lift without moving —
/// produces none. A drag shorter than
/// [TvRemoteConfig.continuousSwipeMoveThreshold] consecutive samples produces
/// none, because the native detector has not committed to a direction yet. And
/// while VoiceOver or Switch Control is running the plugin stops feeding the
/// touch surface to its detector at all, leaving the assistive technology's
/// own navigation alone — though only the touch path is gated, so the outer
/// ring, Menu and the media commands still produce their keys. Raw touch
/// events keep flowing in all three cases.
///
/// Initialize once at app startup with `TvRemoteController.instance.init()`
/// before registering listeners or relying on remote input. Nothing arrives
/// until the native side acknowledges the `configure` call that [init] sends:
/// that handshake is what opens the plugin's channel, and a failure to
/// complete it is reported through `FlutterError.reportError`.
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
  /// Native announces a down immediately before the key itself, so the entry
  /// is already here by the time `Focus.onKeyEvent` runs, and announces the up
  /// immediately after its key, so the entry is still here while a
  /// `KeyUpEvent` handler runs. It stands through auto-repeat — a repeat
  /// announces nothing. Keys from anywhere else, a hardware keyboard or a
  /// `sendKey:` call, never appear here at all.
  final _keyOrigins = <int, TvKeyOrigin>{};
  bool _initialized = false;

  /// Whether native has ever acknowledged a `configure` call.
  ///
  /// The retry loop gives up when its generation is superseded, so without
  /// this an app that reassigns [config] per screen supersedes each push in
  /// turn and the failure is never reported — the case where reporting matters
  /// most, because the gate native opens on `configure` has then never opened
  /// at all.
  bool _configEverAcknowledged = false;

  /// Reported at most once: a permanently unreachable native side would
  /// otherwise fill the log.
  ///
  /// One latch and not one per severity. [_configEverAcknowledged] only ever
  /// goes from false to true, so a report of the lesser kind — a push that
  /// failed after the channel had already opened — cannot precede a dead
  /// handshake and so cannot consume its report.
  bool _configFailureReported = false;

  /// Failed `configure` attempts since the last acknowledgement, counted
  /// across pushes rather than per loop.
  ///
  /// A loop that is superseded cannot report — it has no way to know whether
  /// the newer push is about to land — so without a count that outlives it,
  /// an app reassigning [config] per screen supersedes every push in turn and
  /// nothing ever reaches the budget that does the reporting.
  int _unacknowledgedConfigAttempts = 0;
  Object? _lastConfigError;
  StackTrace? _lastConfigStack;

  /// Reported at most once: a stream of unreadable announcements says the
  /// same thing every time.
  bool _malformedAnnouncementReported = false;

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
    _keyOrigins.clear();
    _config = const TvRemoteConfig();
    _initialized = false;
    _configEverAcknowledged = false;
    _configFailureReported = false;
    _unacknowledgedConfigAttempts = 0;
    _lastConfigError = null;
    _lastConfigStack = null;
    _malformedAnnouncementReported = false;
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
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      if (generation != _configPushGeneration || !_initialized) {
        // Superseded, or reset. Nothing to retry and nothing to report: the
        // newer push carries this config's values too, and it is the one in a
        // position to say whether the handshake landed.
        //
        // Reporting from here — which this did — fired on an ordinary cold
        // start. `init()` plus a `config` assignment in the same turn is two
        // pushes; the first throws MissingPluginException once, which is the
        // documented normal path, then sees itself superseded and declares the
        // touchpad dead. The newer push would land 100 ms later. Worse, that
        // report latched, so the handshake that really was dead got reported
        // with the wrong diagnosis and the correct report was suppressed.
        //
        // The property that branch was added for — chained supersessions must
        // not postpone the report forever — is kept by counting the failed
        // attempts across pushes instead. See the check below.
        return;
      }
      if (!_configEverAcknowledged &&
          _unacknowledgedConfigAttempts >= maxAttempts) {
        _reportConfigFailure(
          error: _lastConfigError,
          stack: _lastConfigStack,
          handshakeDead: true,
          detail: 'no `configure` was acknowledged in '
              '$_unacknowledgedConfigAttempts attempts across every push so '
              'far, ${retryDelay.inMilliseconds} ms apart',
        );
        return;
      }
      try {
        await TvRemoteChannels.button.invokeMethod<void>(
          TvRemoteProtocol.methodConfigure,
          _config.toMap(),
        );
        // Native opens its touches channel on this call, and that is what the
        // failure report below is really about.
        _configEverAcknowledged = true;
        _unacknowledgedConfigAttempts = 0;
        _lastConfigError = null;
        _lastConfigStack = null;
        return;
      } on MissingPluginException catch (error, stack) {
        // The handshake race this loop exists for: native
        // `FlutterTvRemotePlugin` hasn't registered its handler yet. Retry.
        _rememberConfigError(error, stack);
        await Future<void>.delayed(retryDelay);
      } on PlatformException catch (error, stack) {
        // Native is reachable but rejected the call (e.g. handler registered
        // mid-startup). Retry in case it is transient. Any other error type
        // (e.g. a serialization bug in _config.toMap()) is deliberately NOT
        // caught — it propagates as an async error rather than being silently
        // retried 50× and dropped indistinguishably from the race.
        _rememberConfigError(error, stack);
        await Future<void>.delayed(retryDelay);
      }
    }
    _reportConfigFailure(
      error: _lastConfigError,
      stack: _lastConfigStack,
      handshakeDead: !_configEverAcknowledged,
      detail: 'it was not acknowledged after $maxAttempts attempts '
          '${retryDelay.inMilliseconds} ms apart',
    );
  }

  void _rememberConfigError(Object error, StackTrace stack) {
    _lastConfigError = error;
    _lastConfigStack = stack;
    _unacknowledgedConfigAttempts++;
  }

  /// Surface a `configure` call that was never acknowledged.
  ///
  /// Two different failures, told apart by [handshakeDead]: one where native
  /// has never acknowledged anything, which leaves the whole input path dead,
  /// and one where it has, which only means these values did not reach it.
  /// The first used to be reported in the words of the second, reading as a
  /// missed optimisation rather than a dead touchpad.
  ///
  /// Reported at most once per controller — a permanently unreachable native
  /// side would otherwise fill the log, and the first report says everything
  /// the tenth would.
  void _reportConfigFailure({
    required Object? error,
    required StackTrace? stack,
    required String detail,
    required bool handshakeDead,
  }) {
    if (_configFailureReported || !_initialized) {
      return;
    }
    _configFailureReported = true;
    FlutterError.reportError(FlutterErrorDetails(
      exception: error ??
          StateError('TV remote configure handshake was never acknowledged'),
      stack: stack,
      library: 'flutter_tvos',
      context: ErrorDescription(
        handshakeDead
            ? 'while configuring the TV remote touchpad: $detail. Native opens '
                'its touches channel only on a `configure` it has '
                'acknowledged, and it has acknowledged none — so no touch '
                'events, no swipe events, no click brackets and no key-source '
                'announcements reach Dart. TvRemoteController.sourceOf answers '
                'null for every key, addRawListener never fires, and custom '
                'TvRemoteConfig values are not applied either, which is the '
                'lesser half of it.'
            : 'while configuring the TV remote touchpad: $detail. An earlier '
                'configure was acknowledged, so the touchpad is live and '
                'running on the tuning it already has — these '
                'TvRemoteConfig values are the only thing that did not reach '
                'it.',
      ),
    ));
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
  /// Null means "cannot say", not "not a swipe". Three ways to get it: the key
  /// is no longer held; nothing announced it, because this plugin announces
  /// only the keys it synthesises itself; or the native `configure` handshake
  /// has not been acknowledged, which leaves the channel shut and every key
  /// unannounced. Which keys a hardware keyboard produces on tvOS is not
  /// something this package has measured, so do not rely on it either way.
  ///
  /// A source named by a newer engine than this package knows also reads as
  /// null here, since reporting it as one of the names above would be a lie —
  /// but [originOf] is not null in that case and still reports the actuation.
  ///
  /// Decide what a screen does with null explicitly rather than treating it as
  /// any particular source.
  TvKeySource? sourceOf(LogicalKeyboardKey key) => originOf(key)?.source;

  /// What produced [key] — its source and whether a finger was on the surface
  /// — or null if this plugin did not announce it or it is no longer held.
  ///
  /// [sourceOf] is the common half of this. Reach for this one when the source
  /// alone cannot answer: a press of the touch surface and a game
  /// controller's primary button are both [TvKeySource.click], and only
  /// [TvKeyOrigin.touchInFlight] separates them. It is also what still answers
  /// under an engine that names a source this package does not know, where
  /// [sourceOf] is null and the origin is not.
  TvKeyOrigin? originOf(LogicalKeyboardKey key) => _keyOrigins[key.keyId];

  /// Test-only: stand in for native and announce that [key] came from
  /// [source], optionally stating whether a finger was on the surface.
  ///
  /// This exists so an app's own tests can cover the branch they wrote —
  /// "ignore an arrow that came from a swipe" — without crafting a message in
  /// a wire format that is internal to this package and free to change.
  /// Pair it with [debugReset] in `tearDown`, since what it records outlives
  /// a single test otherwise. Use [debugForgetKeySource] for the release:
  /// a null [source] here states an origin whose source this package does not
  /// know, which is a different thing from no origin at all.
  ///
  /// ```dart
  /// TvRemoteController.instance.debugInit();
  /// TvRemoteController.instance
  ///     .debugAnnounceKeySource(LogicalKeyboardKey.arrowRight,
  ///         TvKeySource.swipe);
  /// await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  /// ```
  @visibleForTesting
  void debugAnnounceKeySource(LogicalKeyboardKey key, TvKeySource? source,
      {bool? touchInFlight}) {
    _keyOrigins[key.keyId] =
        TvKeyOrigin(source: source, touchInFlight: touchInFlight);
  }

  /// Test-only: stand in for native and announce that [key] was released.
  ///
  /// Split from [debugAnnounceKeySource] because a null source and a released
  /// key are not the same state, and one method could not say both.
  @visibleForTesting
  void debugForgetKeySource(LogicalKeyboardKey key) {
    _keyOrigins.remove(key.keyId);
  }

  Future<dynamic> _onTouchMessage(dynamic message) async {
    if (message is! Map) {
      return null;
    }
    final Object? typeStr = message[TvRemoteProtocol.fieldType];
    if (typeStr == TvRemoteProtocol.messageTypeKey) {
      // Not a touch: it carries no coordinates. The phase parse below would
      // reject this type too, so this branch is not what keeps a phantom event
      // at (0, 0) off the raw listeners today — it is what keeps one off them
      // if `key` is ever added to the phase table.
      _onKeyProvenance(message);
      return null;
    }

    final phase = _phaseFromString(typeStr);
    if (phase == null) {
      return null;
    }

    final Object? rawX = message[TvRemoteProtocol.fieldX];
    final Object? rawY = message[TvRemoteProtocol.fieldY];
    final bool needsPosition = phase == TvRemoteTouchPhase.started ||
        phase == TvRemoteTouchPhase.move ||
        phase == TvRemoteTouchPhase.loc;
    if (needsPosition && (rawX is! num || rawY is! num)) {
      // Dropped only where the position is the payload. Defaulting it to 0.0,
      // which is what `?? 0.0` did, made a malformed `move` read as a jump to
      // the centre of the pad, and the swipe detector turned that jump into a
      // SwipeEvent an app would act on.
      return null;
    }
    // The terminating phases read no position — `ended` and `cancelled` call
    // `onEnd()`, which takes no arguments, and the click brackets carry zeroes
    // by protocol. Dropping one of those over an unreadable coordinate would
    // leave the swipe detector active with a stale segment start, so the next
    // move would be measured from the previous gesture. The engine half of
    // this same change fixed exactly that shape of bug — a release has to be
    // heard whether or not the surface can be measured — and this is the Dart
    // side of the same rule.
    final double x = rawX is num ? rawX.toDouble() : 0.0;
    final double y = rawY is num ? rawY.toDouble() : 0.0;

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
  /// Native sends a down immediately *before* its key — after it the answer is
  /// useless, `Focus.onKeyEvent` having already run — and the up immediately
  /// *after* its key, so a `KeyUpEvent` handler can still read the entry.
  void _onKeyProvenance(Map<dynamic, dynamic> message) {
    final Object? logical = message[TvRemoteProtocol.fieldLogical];
    if (logical is! num || logical != logical.roundToDouble()) {
      _reportMalformedAnnouncement(TvRemoteProtocol.fieldLogical, logical);
      // Nothing to key the entry on. Guessing which key was meant could
      // attribute this source to whatever happens to be held, so the whole
      // message goes: a malformed announcement must change nothing.
      //
      // `num` and not `int`: these ids arrive through JSONMessageCodec, which
      // is free to hand back 4294968068.0 for a whole number, and did on some
      // runtimes. Reading only `int` dropped every announcement there and
      // disabled the feature wholesale.
      //
      // The check above establishes only that the value is whole, which is
      // what `toInt()` needs in order not to truncate. It says nothing about
      // magnitude: a whole double past 2^53 would pass it. That every id in
      // this protocol is far below 2^53 rests on the encoding table, not on
      // this check, and a value large enough to matter would be a protocol
      // break rather than a rounding question.
      return;
    }
    final int keyId = logical.toInt();
    final Object? down = message[TvRemoteProtocol.fieldDown];
    if (down != true) {
      // Anything that is not `true` releases the key. Not "change nothing",
      // which is what this said a few commits ago and got the cost asymmetry
      // backwards. Dropping an entry for a key that is still held costs one
      // wrong answer: `sourceOf` says "cannot say" once, and the next down
      // re-announces. Keeping an entry for a key that was released costs
      // every answer afterwards — `TvKeyFilter.ignoringSwipes` reads the
      // stale `swipe` on every later press of that key, returns `ignored`
      // every time, and the app's handler for it is dead for the life of the
      // process. A screen that stops responding is worse than a guarantee
      // that lapses.
      _keyOrigins.remove(keyId);
      if (down != false) {
        _reportMalformedAnnouncement(TvRemoteProtocol.fieldDown, down);
      }
      return;
    }
    final Object? source = message[TvRemoteProtocol.fieldSource];
    if (source != null && source is! String) {
      // Malformed, which is not the same as unknown. An absent source is
      // legitimate — the plugin has a deliberately unattributed path that
      // announces the actuation under no name — but a source of the wrong
      // type means the two ends disagree about the format, and overwriting a
      // good entry on the strength of it would replace a source the app can
      // read with one it cannot.
      _reportMalformedAnnouncement(TvRemoteProtocol.fieldSource, source);
      return;
    }
    _keyOrigins[keyId] = TvKeyOrigin(
      // Null when native named a source this version does not know. The entry
      // is still recorded: dropping it would take the actuation with it, and
      // that half still answers. Recording null also clears any stale source
      // left by an earlier down, which is the half that must not persist.
      source: TvKeySource._fromWire(source),
      touchInFlight:
          _touchInFlightFromWire(message[TvRemoteProtocol.fieldActuation]),
    );
  }

  /// Say once per controller that a key announcement could not be read.
  ///
  /// One malformed message is nothing to report — it changes nothing and the
  /// next one is fine. A *stream* of them is the whole feature failing: the
  /// map stays empty, `sourceOf` answers null for every key, and
  /// `TvKeyFilter` passes everything through, which by design looks exactly
  /// like an app with no remote handling at all. Six months later the only
  /// thing a debugger needs is the field and the type that arrived in it.
  void _reportMalformedAnnouncement(String field, Object? value) {
    if (_malformedAnnouncementReported) {
      return;
    }
    _malformedAnnouncementReported = true;
    FlutterError.reportError(FlutterErrorDetails(
      exception: StateError('TV remote key announcement carries an unreadable '
          '`$field`: ${value.runtimeType} ($value)'),
      library: 'flutter_tvos',
      context: ErrorDescription(
        'while reading a key-provenance message from the native remote '
        'plugin. Announcements that cannot be read are dropped, so '
        'TvRemoteController.sourceOf and originOf answer null for every key '
        'and TvKeyFilter stops filtering — which is indistinguishable from an '
        'app that never asked. This normally means the engine\'s '
        'FlutterTvRemotePlugin and this package disagree about the wire '
        'format; check the engine version against this package\'s.',
      ),
    ));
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

/// Three states, not two: null is "native said nothing, or said something
/// this version does not recognise". A future value would read as null here
/// rather than being forced into one of the two buckets it is not.
bool? _touchInFlightFromWire(Object? actuation) {
  switch (actuation) {
    case TvRemoteProtocol.actuationTouch:
      return true;
    case TvRemoteProtocol.actuationMechanical:
      return false;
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

// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async' show Completer, Timer, unawaited;

import 'package:flutter/foundation.dart'
    show
        ErrorDescription,
        FlutterError,
        FlutterErrorDetails,
        VoidCallback,
        visibleForTesting;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MissingPluginException, PlatformException;

import '../platform_extension.dart' show FlutterTvosPlatform;
import 'swipe_detector.dart';
import 'tv_remote_channels.dart';
import 'tv_remote_protocol.dart';

/// Runtime configuration for [TvRemoteController].
///
/// All tuning is shipped to the native plugin when
/// [TvRemoteController.config] is assigned (and once at
/// [TvRemoteController.init]) via the `configure` method on the plugin's
/// method channel, which is internal to this package. Mutations take effect
/// on the next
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
  /// What native reported. Either may be null, and they mean different things
  /// when they are — see each.
  const TvKeyOrigin({required this.sourceName, required this.touchInFlight});

  /// The name native gave the source, verbatim, or null if it named none.
  ///
  /// [source] is this resolved against the sources this version knows, and is
  /// what almost every app wants. Reach for the raw name in the one case
  /// [source] cannot serve: an engine newer than the package named a source
  /// this version has never heard of, [source] is null, and the only way to
  /// find out *which* one — in a log, in field telemetry, in a bug report —
  /// is to read what it actually said.
  ///
  /// Keeping it is the whole reason this is additive rather than breaking. The
  /// alternative, discovered later, is minting an unknown [TvKeySource] from
  /// the name: that flips [TvRemoteController.sourceOf] from null to non-null
  /// and inverts every shipped `source != swipe` branch at once.
  final String? sourceName;

  /// Where the key came from, or null when native named a source this version
  /// of the package does not know.
  ///
  /// Null here does not mean "no source": it means this package cannot name
  /// it. [sourceName] still says what native called it, and [touchInFlight] is
  /// still answerable — which is the point of having all three. An app can
  /// still tell a finger from a button under an engine newer than itself, and
  /// can still report what it saw.
  ///
  /// Derived rather than stored, so an origin whose [source] disagrees with
  /// its [sourceName] cannot be constructed at all.
  TvKeySource? get source => TvKeySource._fromWire(sourceName);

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

  // Over the raw name, not the resolved source: two origins native named
  // differently are different origins even where this version resolves both
  // to null. Comparing the resolved value would make every unknown source
  // equal to every other one.
  @override
  bool operator ==(Object other) =>
      other is TvKeyOrigin &&
      other.sourceName == sourceName &&
      other.touchInFlight == touchInFlight;

  @override
  int get hashCode => Object.hash(sourceName, touchInFlight);

  @override
  String toString() => 'TvKeyOrigin(source: ${source ?? sourceName}, '
      'touchInFlight: $touchInFlight)';
}

/// What the engine underneath this package can do, as it answered the
/// `configure` handshake.
///
/// Read it with [TvRemoteController.capabilities]. Its reason for existing is
/// narrow and important: without it, [TvRemoteController.sourceOf] returning
/// null cannot be told apart from an engine that never announces provenance at
/// all. An app shipping against a mixed fleet would have to assume the worse of
/// the two for every engine, and degrade the ones that work.
///
/// Only the producer can answer this, and only in a handshake the package
/// already performs: an engine built without the reply can never be taught to
/// send one.
final class TvRemoteCapabilities {
  /// Usually read, not constructed. Public so an app's own tests can state the
  /// engine they are pretending to run on — see [TvRemoteCapabilities.forTest],
  /// which spells the features as booleans.
  TvRemoteCapabilities({
    required this.protocolVersion,
    required Set<String> features,
  }) : features = Set<String>.unmodifiable(features);

  /// What an engine with these capabilities would report.
  ///
  /// The feature names are this package's own wire vocabulary and are
  /// deliberately not exported, so naming them as booleans is the supported way
  /// to build this. Hand the result to
  /// [TvRemoteController.debugAnnounceCapabilities]; between the two, a test
  /// can put the controller in any of the three states the `announces*` getters
  /// report without knowing the `configure` reply's format.
  ///
  /// [protocolVersion] defaults to null, which the getters ignore — an
  /// unreadable version is reported and then set aside, precisely so it cannot
  /// cost a features list that arrived intact.
  @visibleForTesting
  factory TvRemoteCapabilities.forTest({
    bool announcesKeySources = false,
    bool announcesKeyActuation = false,
    bool announcesReleaseReason = false,
    int? protocolVersion,
  }) {
    return TvRemoteCapabilities(
      protocolVersion: protocolVersion,
      features: <String>{
        if (announcesKeySources) TvRemoteProtocol.featureKeySources,
        if (announcesKeyActuation) TvRemoteProtocol.featureKeyActuation,
        if (announcesReleaseReason) TvRemoteProtocol.featureReleaseReason,
      },
    );
  }

  /// Goes up when the wire changes in a way a consumer must notice, or null if
  /// this engine stated no readable version.
  ///
  /// Compare [features] instead wherever you can: a version comparison asks
  /// "is this engine new enough", which stops being the right question the
  /// moment one capability ships without another. Null here says nothing about
  /// the capabilities beside it — an unreadable version is reported and then
  /// ignored, precisely so it cannot cost an app a features list that arrived
  /// intact.
  final int? protocolVersion;

  /// The capabilities this engine named, verbatim.
  ///
  /// Kept as raw strings for the same reason [TvKeyOrigin.sourceName] is: a
  /// newer engine can name one this version has never heard of, and an app
  /// should be able to report what it saw.
  ///
  /// Unmodifiable, like [TvKeys]. Handed out mutable, `features.add(...)` would
  /// make [announcesKeySources] answer true for a capability this engine never
  /// claimed, for the rest of the process.
  final Set<String> features;

  /// Whether this engine announces where a key came from at all.
  bool get announcesKeySources =>
      features.contains(TvRemoteProtocol.featureKeySources);

  /// Whether its announcements carry [TvKeyOrigin.touchInFlight].
  bool get announcesKeyActuation =>
      features.contains(TvRemoteProtocol.featureKeyActuation);

  /// Whether its ups say why the key was released. See
  /// [TvRemoteController.addKeyReleaseListener].
  bool get announcesReleaseReason =>
      features.contains(TvRemoteProtocol.featureReleaseReason);

  // Both siblings in this file carry value equality, and [forTest] makes
  // `expect(controller.capabilities, TvRemoteCapabilities.forTest(...))` the
  // obvious assertion -- which would fail on identity, reporting two
  // structurally identical objects as different. Added before 1.2.0 publishes:
  // adding it later would change the behaviour of anyone keying a Set or Map on
  // one of these.
  @override
  bool operator ==(Object other) =>
      other is TvRemoteCapabilities &&
      other.protocolVersion == protocolVersion &&
      other.features.length == features.length &&
      other.features.containsAll(features);

  @override
  int get hashCode =>
      Object.hash(protocolVersion, Object.hashAllUnordered(features));

  @override
  String toString() => 'TvRemoteCapabilities(protocol: $protocolVersion, '
      'features: ${features.join(', ')})';
}

/// A key this plugin had announced has been released, and why.
///
/// Delivered to [TvRemoteController.addKeyReleaseListener] rather than read
/// back from a lookup, because the reason is not available while the matching
/// `KeyUpEvent` handler runs: native announces an up *after* the key event, so
/// that a handler asking what the release came from can still read the entry.
/// The reason therefore arrives one message later, and a listener is the only
/// seam that can carry it.
///
/// This is the seam a screen should gate a held action on. An app that commits
/// a hold-to-seek or completes a press-and-hold ring on the raw `KeyUpEvent`
/// commits it when the view controller goes away or when assistive navigation
/// takes the touch surface mid-drag — neither of which the viewer did.
final class TvKeyRelease {
  /// Usually read, not constructed. Public so an app's own tests can state a
  /// release without crafting a wire message.
  const TvKeyRelease({
    required this.key,
    required this.reasonName,
    this.origin,
  });

  /// The key that came up.
  final LogicalKeyboardKey key;

  /// Where the hold this ends began, as it was recorded on the key's down, or
  /// null if this version could not name it.
  ///
  /// Carried on the event because it cannot be looked up: the entry is dropped
  /// in the same breath as this is delivered, so [TvRemoteController.originOf]
  /// already answers null by the time a listener runs.
  ///
  /// It names the input that *opened* the hold, and nothing more. A hold can
  /// change hands: a directional button on the outer ring is an edge of the
  /// touch surface, so a thumb is on the pad whenever one is held, and either
  /// input can carry a key the other opened. Nothing is announced when that
  /// happens, so this does not answer whether a hold was deliberate — gate a
  /// held action on [wasSynthetic] and on the hold having reached auto-repeat
  /// instead. See "Completing a held action" in the README.
  final TvKeyOrigin? origin;

  /// What native called the reason, verbatim, or null if it named none —
  /// which is what an engine older than this field does.
  final String? reasonName;

  /// Whether nothing the user did ended this hold.
  ///
  /// False for a release the user made, and false for anything this version
  /// cannot name, including an engine that says nothing. That asymmetry is
  /// deliberate and is the safe direction: a hold that completes when it
  /// should not is a wrong action, but a hold that can never complete is a
  /// screen that looks dead, which is worse. Check
  /// [TvRemoteCapabilities.announcesReleaseReason] if an app needs to know
  /// which of the two silences it is looking at.
  bool get wasSynthetic => reasonName == TvRemoteProtocol.releasedSynthetic;

  /// Whether the viewer is the one who ended this hold.
  ///
  /// Not the negation of [wasSynthetic], and that is the point. Both are false
  /// when the reason is absent or unreadable, so the three answers stay
  /// distinguishable: the viewer did it, the plugin did it, or nobody said.
  /// Written `release.reasonName != 'user'` by hand — the obvious phrasing of
  /// the same question — it would read true for every engine older than the
  /// field and invert the fail-open choice [wasSynthetic] documents, making the
  /// hold never complete.
  bool get wasUserRelease => reasonName == TvRemoteProtocol.releasedUser;

  @override
  bool operator ==(Object other) =>
      other is TvKeyRelease &&
      other.key == key &&
      other.reasonName == reasonName &&
      other.origin == origin;

  @override
  int get hashCode => Object.hash(key, reasonName, origin);

  @override
  String toString() =>
      'TvKeyRelease(${key.debugName ?? key.keyId}, reason: $reasonName, '
      'origin: $origin)';
}

/// Signature for key-release listeners. See
/// [TvRemoteController.addKeyReleaseListener].
typedef TvKeyReleaseListener = void Function(TvKeyRelease release);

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
  final _keyReleaseListeners = <TvKeyReleaseListener>[];

  /// What the engine answered the handshake with, or null if it answered
  /// nothing — which is what every engine built before the reply existed does,
  /// and also what a reply this package could not read leaves behind.
  /// Distinguishing either from "the handshake has not landed yet" is what
  /// [_configEverAcknowledged] is for; see [capabilities] for every state that
  /// reaches null here, and [announcesKeySources] for how they read.
  TvRemoteCapabilities? _capabilities;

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

  /// Whether the handshake has been concluded dead: its attempt budget drained
  /// without a single acknowledgement.
  ///
  /// Deliberately not [_configFailureReported]. That one is about the log and
  /// latches for the life of the controller; this one is about what the
  /// capability getters know, and a new push reopens the question. Collapsing
  /// the two made a second drained budget silent *and* unreadable.
  bool _handshakeDeclaredDead = false;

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
  final Set<String> _malformedFieldsReported = <String>{};
  bool _malformedReplyReported = false;

  /// Set when [init] found it was not running on tvOS.
  ///
  /// The one state where the handshake is neither pending nor given up on and
  /// yet will never land: there is no plugin to answer it. The three capability
  /// getters answer `false` there rather than null, because null is a promise of
  /// an answer later and off tvOS none is coming -- a shared codebase that waits
  /// for one waits for the life of the process.
  bool _notRunningOnTvos = false;

  /// Bumped on every [_pushConfig] (and [debugReset]) so an in-flight retry
  /// loop from a superseded config can detect it is stale and bail out.
  int _configPushGeneration = 0;
  Timer? _configTimeoutTimer;

  /// Wire up channel handlers. Idempotent — subsequent calls are no-ops.
  /// Does nothing if not running on tvOS.
  void init() {
    if (!FlutterTvosPlatform.isTvos && !debugForceTvosForTesting) {
      _notRunningOnTvos = true;
      return;
    }
    _notRunningOnTvos = false;
    _attachChannelHandlers();
  }

  /// Test-only variant that skips the tvOS platform check.
  ///
  /// This pushes the `configure` handshake, which arms a watchdog timer until
  /// native answers. In a `testWidgets` body that leaves `configure`
  /// unanswered, that timer outlives the test and the binding fails with "A
  /// Timer is still pending even after the widget tree was disposed" — the
  /// check runs before `tearDown`, so [debugReset] cannot clear it in time.
  ///
  /// Most tests do not need this at all. Reading [originOf] / [sourceOf], the
  /// filters in `TvKeyFilter`, and stating the engine with
  /// [debugAnnounceCapabilities] all work without a handshake, which covers
  /// every test that is not about the handshake itself. One that is should
  /// answer the `configure` call on the plugin's method channel, or use
  /// `fakeAsync` and elapse past the retries — the channel's name and the
  /// reply's shape are internal to this package, so prefer the former only
  /// inside it.
  @visibleForTesting
  void debugInit() {
    // A real `init` on a non-tvOS host — every `flutter test` run — records
    // that no plugin is coming, which answers the capability getters `false`
    // for the rest of the file. Attaching handlers says the opposite, so the
    // verdict has to go with it or "handshake pending" is unreachable until
    // [debugReset].
    _notRunningOnTvos = false;
    _attachChannelHandlers();
  }

  /// Test-only reset — detaches handlers and clears accumulated state.
  @visibleForTesting
  void debugReset() {
    TvRemoteChannels.touches.setMessageHandler(null);
    _rawListeners.clear();
    _swipeListeners.clear();
    _keyReleaseListeners.clear();
    _capabilities = null;
    _cachedSwipe?.onEnd();
    _cachedSwipe = null;
    _keyOrigins.clear();
    _config = const TvRemoteConfig();
    _initialized = false;
    _configEverAcknowledged = false;
    _configFailureReported = false;
    _handshakeDeclaredDead = false;
    _notRunningOnTvos = false;
    _unacknowledgedConfigAttempts = 0;
    _lastConfigError = null;
    _lastConfigStack = null;
    _malformedFieldsReported.clear();
    _malformedReplyReported = false;
    // Invalidate any in-flight retry loop from a previous test.
    _configPushGeneration++;
    // And stop its clock. Left running, a `configure` the test never answered
    // keeps a timer alive past the end of the test, which fails the widget
    // binding's own invariant check rather than the test's claim. The await it
    // was racing simply never resumes, and the generation bump above means
    // nothing would happen if it did.
    _configTimeoutTimer?.cancel();
    _configTimeoutTimer = null;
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
    if (_handshakeDeclaredDead) {
      // The previous push spent the whole budget and said so. This one is a
      // fresh attempt at a handshake that may since have become possible — the
      // plugin registering late, a view controller attaching, a hot restart —
      // so it gets its own budget rather than inheriting a spent one.
      //
      // Without this the count, which outlives a push by design, was never
      // cleared except by an acknowledgement that could no longer happen: the
      // budget check sits before the `configure` call, so every later push
      // returned without attempting one and provenance stayed dead for the
      // life of the process. A supersession chain still drains the budget,
      // because a superseded loop returns from the generation check above
      // without coming through here.
      _handshakeDeclaredDead = false;
      _unacknowledgedConfigAttempts = 0;
    }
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
    // Long enough that a busy cold start is not mistaken for a dead handler,
    // short enough that the attempt budget still drains inside a few seconds.
    const Duration configReplyTimeout = Duration(seconds: 2);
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
        // The generation is re-checked at the top of each turn, so reaching
        // here means this push is still the newest one. Replacing the premature
        // report with a cross-push attempt count dropped that guard from the
        // terminal report, and a `config` reassignment inside the last retry
        // delay then latched "the touchpad is dead" over a push about to land.
        //
        // The count reaching here spans pushes but not conclusions:
        // [_pushConfig] clears it once this branch has fired, so a later push
        // is attempted on its own budget instead of returning from here
        // without ever calling `configure`.
        _reportConfigFailure(
          error: _lastConfigError,
          stack: _lastConfigStack,
          handshakeDead: true,
          detail: 'no `configure` was acknowledged in '
              '$_unacknowledgedConfigAttempts attempts across every push since '
              'the last one that landed, ${retryDelay.inMilliseconds} ms apart',
        );
        return;
      }
      try {
        // A native side that registers its handler and then never answers
        // consumed no attempt budget and reached no report: every capability
        // getter answered null for the life of the process with an empty log.
        // Only the two catch blocks below advance the counter, so the call has
        // to fail for the loop to make progress.
        //
        // Hand-rolled rather than `Future.timeout` so `debugReset` can cancel
        // it. `timeout` owns its timer and holds it until the inner future
        // completes -- which, for the never-answering case this exists to
        // catch, is never. Any `testWidgets` that called `debugInit` then failed
        // on "a Timer is still pending" -- which this package's own doc-snippet
        // suite still does, and any app test about the handshake has to. A
        // teardown hook that does not finish the teardown is worse than the
        // bug.
        final Completer<Object?> settled = Completer<Object?>();
        _configTimeoutTimer?.cancel();
        final Timer watchdog = Timer(configReplyTimeout, () {
          if (!settled.isCompleted) {
            settled.completeError(PlatformException(
              code: 'configure-timeout',
              message: 'native did not answer `configure` within '
                  '${configReplyTimeout.inMilliseconds} ms',
            ));
          }
        });
        _configTimeoutTimer = watchdog;
        unawaited(TvRemoteChannels.button
            .invokeMethod<Object?>(
              TvRemoteProtocol.methodConfigure,
              _config.toMap(),
            )
            .then((Object? value) {
          if (!settled.isCompleted) {
            settled.complete(value);
          }
        }, onError: (Object error, StackTrace stack) {
          if (!settled.isCompleted) {
            settled.completeError(error, stack);
          }
        }));
        final Object? reply;
        try {
          reply = await settled.future;
        } finally {
          // Cancel our own always, but clear the field only while it still
          // holds ours. A reply that lands after `debugReset` and a fresh push
          // would otherwise cancel the *new* push's watchdog, leaving the
          // handshake this timer exists to guard with no guard at all.
          watchdog.cancel();
          if (identical(_configTimeoutTimer, watchdog)) {
            _configTimeoutTimer = null;
          }
        }
        if (generation != _configPushGeneration || !_initialized) {
          // Superseded or reset while the reply was in flight. Writing
          // capabilities now would resurrect a controller `debugReset` has
          // already cleared, which leaks a faked engine into the next test —
          // and the README asks apps to put `debugReset` in `addTearDown`.
          return;
        }
        // An engine older than the capability reply answers null here, and that
        // is a legitimate answer rather than a failure: the handshake still
        // happened, which is the part the retry loop cares about. Parsing it
        // leaves `_capabilities` null, and the pair of that with an
        // acknowledged handshake is precisely how `announcesKeySources` reports
        // "this engine never announces" rather than "ask again later".
        _capabilities = _capabilitiesFromReply(reply);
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
    if (handshakeDead && _initialized) {
      // Concluding is not the same as reporting. The log is once per
      // controller; this conclusion is what the capability getters read, so a
      // second drained budget has to set it again even though it prints
      // nothing. Hence above the latch, not below it.
      _handshakeDeclaredDead = true;
    }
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

  /// What the engine underneath this app can do, or null if it has not said.
  ///
  /// Null is not one state. Deliberately unnumbered, because this list has
  /// grown once already:
  ///
  ///  * the handshake has not completed yet;
  ///  * it completed against an engine built before the reply existed;
  ///  * it completed against an engine whose reply could not be read — the
  ///    reply was not a map, or its features were not a list. Logged by
  ///    `_reportMalformedConfigureReply`, whose own doc explains why this is
  ///    the serious one: the reply is read once and latched;
  ///  * it was given up on after its attempt budget drained without one
  ///    acknowledgement;
  ///  * [init] found this is not tvOS, so there is no plugin to ask;
  ///  * the handshake threw something the retry loop deliberately does not
  ///    catch — anything that is not [MissingPluginException] or
  ///    [PlatformException], such as a [FormatException] out of the channel
  ///    codec. Nothing is latched in that case, so this and every `announces*`
  ///    getter answer null for the life of the process.
  ///
  /// [announcesKeySources] and its siblings answer the question most screens
  /// actually have without making them tell these apart, and they read false
  /// for all of the above **except** the first and the last, which read null.
  /// Those two are not alike: the first means ask again later, the last means
  /// nothing is coming and the error is on the console. An app that treats
  /// every null as "wait" waits forever on the last one.
  TvRemoteCapabilities? get capabilities => _capabilities;

  /// Whether this engine announces where a key came from — null while that is
  /// still unknown.
  ///
  /// Three states, because collapsing them is the mistake this exists to
  /// prevent:
  ///
  ///  * **null** — the `configure` handshake has not completed and has not
  ///    been given up on. Nothing can be concluded from [sourceOf] returning
  ///    null yet. One null does not mean "ask again later", though: a
  ///    handshake that threw something the retry loop does not catch latches
  ///    nothing, so this reads null for the life of the process with the error
  ///    on the console. See [capabilities] for the full list.
  ///  * **false** — nothing is coming. The handshake completed against an
  ///    engine that does not announce provenance, or against one whose reply
  ///    could not be read at all, or it was given up on after its attempt
  ///    budget drained without one acknowledgement, or [init] found this is not
  ///    tvOS at all and there is no plugin to answer. In every case
  ///    [sourceOf] answers null for every key, and a screen that needs the
  ///    distinction has to fall back rather than wait. If the handshake was
  ///    given up on rather than answered, reassigning [config] reopens the
  ///    question and puts this back to null while the new push is in flight —
  ///    on tvOS; off it there is nothing to reopen. If it *was* answered, by an
  ///    engine that announces nothing, no reassignment changes the answer:
  ///    [capabilities] is cleared only by [debugReset].
  ///  * **true** — it announces. A null from [sourceOf] then means what its
  ///    own documentation says: this plugin did not produce that key, or the
  ///    key is no longer held.
  ///
  /// Without this an app shipping against a mixed engine fleet has to assume
  /// the worst for all of them, which degrades the engines that work.
  bool? get announcesKeySources {
    if (_capabilities != null) {
      return _capabilities!.announcesKeySources;
    }
    return _configEverAcknowledged || _handshakeDeclaredDead || _notRunningOnTvos
        ? false
        : null;
  }

  /// Whether this engine states whether a finger was on the touch surface —
  /// null while that is still unknown. Three states, read exactly as
  /// [announcesKeySources].
  bool? get announcesKeyActuation {
    if (_capabilities != null) {
      return _capabilities!.announcesKeyActuation;
    }
    return _configEverAcknowledged || _handshakeDeclaredDead || _notRunningOnTvos
        ? false
        : null;
  }

  /// Whether this engine states why a key was released — null while that is
  /// still unknown. Three states, read exactly as [announcesKeySources].
  ///
  /// This is the one [TvKeyRelease.wasSynthetic] points at. Reading it off
  /// [capabilities] instead collapses "the handshake has not landed" into
  /// "this engine says nothing" — the very conflation these getters exist to
  /// prevent, and unanswerable at the moment an app most wants to ask.
  bool? get announcesReleaseReason {
    if (_capabilities != null) {
      return _capabilities!.announcesReleaseReason;
    }
    return _configEverAcknowledged || _handshakeDeclaredDead || _notRunningOnTvos
        ? false
        : null;
  }

  /// Read the `configure` reply, tolerating everything an older or newer
  /// engine might put there.
  ///
  /// Returns null for an engine that replied nothing, and for a reply this
  /// version cannot make sense of — in both cases the honest answer is "no
  /// capabilities stated", and inventing a protocol version from a malformed
  /// reply would be worse than admitting it.
  TvRemoteCapabilities? _capabilitiesFromReply(Object? reply) {
    if (reply == null) {
      // An engine older than this reply. Not malformed, and nothing to report:
      // the pair of a null here with an acknowledged handshake is exactly how
      // the three capability getters say "this engine never announces".
      return null;
    }
    if (reply is! Map) {
      _reportMalformedConfigureReply('the reply itself', reply);
      return null;
    }
    final Object? features = reply[TvRemoteProtocol.replyFeatures];
    if (features is! List) {
      _reportMalformedConfigureReply(TvRemoteProtocol.replyFeatures, features);
      return null;
    }
    final Object? protocol = reply[TvRemoteProtocol.replyProtocol];
    // `num` and not `int`: this crosses JSONMethodCodec, which is free to hand
    // back 1.0 for a whole number — the same trap the logical key id hit, where
    // reading only `int` disabled the feature wholesale on some runtimes.
    //
    // `isFinite` and not just the whole-number test: infinity passes
    // `== roundToDouble()` (NaN does not, since NaN equals nothing), and
    // `double.infinity.toInt()` throws UnsupportedError. That escaped the retry
    // loop, which catches only MissingPluginException and PlatformException, so
    // the handshake was never marked acknowledged and every capability getter
    // answered null for the life of the process with nothing in the log.
    final int? protocolVersion =
        protocol is num && protocol.isFinite && protocol == protocol.roundToDouble()
            ? protocol.toInt()
            : null;
    if (protocolVersion == null) {
      // Reported, but it does not cost the features. Throwing away a features
      // list that parsed perfectly because the version beside it did not is the
      // opposite of the rule stated just below, and the version is the part of
      // this reply nothing is supposed to branch on.
      _reportMalformedConfigureReply(TvRemoteProtocol.replyProtocol, protocol);
    }
    return TvRemoteCapabilities(
      protocolVersion: protocolVersion,
      // Non-string entries are dropped rather than rejecting the whole reply:
      // one unreadable name must not cost an app the capabilities that did
      // arrive intact.
      features: features.whereType<String>().toSet(),
    );
  }

  /// Say once that the `configure` reply could not be read.
  ///
  /// Louder than it looks. A malformed announcement self-heals on the next good
  /// message; this reply is read once and latched, so an unreadable one turns
  /// every capability getter into a definite "this engine announces nothing"
  /// for the life of the process, and an app that follows this package's own
  /// advice then degrades a fleet that works.
  void _reportMalformedConfigureReply(String field, Object? value) {
    if (_malformedReplyReported) {
      return;
    }
    _malformedReplyReported = true;
    FlutterError.reportError(FlutterErrorDetails(
      exception: StateError('TV remote `configure` reply carries an unreadable '
          '`$field`: ${value.runtimeType} ($value)'),
      library: 'flutter_tvos',
      context: ErrorDescription(
        'while reading what the native remote plugin says this engine can do. '
        'A reply that cannot be read is treated as an engine that states no '
        'capabilities, so TvRemoteController.announcesKeySources and its two '
        'siblings answer false for the life of the process even if this engine '
        'does announce. This normally means the engine\'s '
        'FlutterTvRemotePlugin and this package disagree about the wire '
        'format; check the engine version against this package\'s.',
      ),
    ));
  }

  /// Be told when a key this plugin announced is released, and why.
  ///
  /// Gate a held action on this rather than on the raw `KeyUpEvent`. The view
  /// controller going away, assistive navigation taking the touch surface, and
  /// UIKit cancelling the gesture — Siri, a system overlay, the screen saver,
  /// the gesture losing to another recognizer, or an embedded platform view
  /// taking the touch — all release every key still held, announced to Flutter
  /// exactly like a release the viewer made. A hold-to-seek that commits on the
  /// up therefore commits a seek nobody asked for.
  ///
  /// Backgrounding belongs in that list as well: tvOS releases every key still
  /// held at `AppLifecycleState.inactive` — a second before the app stops being
  /// visible — and marks the release as one the viewer did not make. Measured
  /// on the tvOS 18.5 Simulator with a directional press; a swipe-driven arrow
  /// takes a different path here and has not been measured.
  ///
  /// ```dart
  /// TvRemoteController.instance.addKeyReleaseListener((TvKeyRelease release) {
  ///   if (release.key != LogicalKeyboardKey.arrowRight) return;
  ///   if (release.wasSynthetic) {
  ///     abandonSeek();   // the input was taken away mid-hold
  ///   } else {
  ///     commitSeek();    // the viewer let go
  ///   }
  /// });
  /// ```
  ///
  /// Fires once per real up, just after the key event — on an engine that
  /// announces releases at all. One built before this feature sends no release
  /// announcement rather than an unnamed one, so this never fires there and a
  /// hold gated on it alone never completes: the progress ring stays full and
  /// the action is never taken. The announcements arrive with the engine that
  /// ships this feature, which is versioned separately from this package, so
  /// read [announcesReleaseReason] rather than a version number — including
  /// rather than a claim about the fleet made when this line was written.
  /// Read [announcesReleaseReason] and complete on the raw `KeyUpEvent` when it
  /// is not `true` — the README's recipe shows the gate, latched at the key
  /// down so a handshake landing mid-hold cannot complete one press twice.
  ///
  /// Returns the removal. Calling it is the same as passing the listener to
  /// [removeKeyReleaseListener], and it exists because removal is by closure
  /// identity: an app that passes a lambda here and a *different* lambda
  /// spelling the same thing to the remove method leaks the first one
  /// silently. [debugReset] clears the list.
  ///
  /// This fan-out is process-wide and keyed on the logical key alone. A screen
  /// covered by a pushed route is not disposed, so it keeps hearing releases
  /// the viewer made on the screen above it — gate on the route, the way the
  /// recipe in the README does, or a covered player commits a seek that was
  /// never its own.
  VoidCallback addKeyReleaseListener(TvKeyReleaseListener listener) {
    _keyReleaseListeners.add(listener);
    return () => removeKeyReleaseListener(listener);
  }

  /// Stop being told. Removing a listener that was never added does nothing —
  /// including the common case of passing a *differently written* lambda that
  /// does the same thing, which silently leaks the one actually registered.
  /// Prefer the removal [addKeyReleaseListener] hands back.
  void removeKeyReleaseListener(TvKeyReleaseListener listener) {
    _keyReleaseListeners.remove(listener);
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
  /// a single test otherwise. Use [debugAnnounceKeyRelease] for the release:
  /// a null [source] here states an origin whose source this package does not
  /// know, which is a different thing from no origin at all.
  ///
  /// Reading the record needs no handshake, so no [debugInit] here: it arms a
  /// watchdog the test body outlives unless the `configure` call is answered.
  ///
  /// ```dart
  /// TvRemoteController.instance
  ///     .debugAnnounceKeySource(LogicalKeyboardKey.arrowRight,
  ///         TvKeySource.swipe);
  /// await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  /// ```
  @visibleForTesting
  void debugAnnounceKeySource(LogicalKeyboardKey key, TvKeySource? source,
      {bool? touchInFlight, String? sourceName}) {
    // Passing both and having them disagree would state an origin native
    // cannot produce, and the test built on it would prove nothing about this
    // package. [sourceName] alone is how a test says "an engine newer than
    // this package named something" — the case [source] cannot express,
    // because by definition there is no constant for it.
    assert(
      source == null || sourceName == null || sourceName == source.name,
      'source $source and sourceName $sourceName disagree',
    );
    _keyOrigins[key.keyId] = TvKeyOrigin(
      sourceName: sourceName ?? source?.name,
      touchInFlight: touchInFlight,
    );
  }

  /// Test-only: drop the record of [key] without announcing anything.
  ///
  /// Split from [debugAnnounceKeySource] because a null source and a released
  /// key are not the same state, and one method could not say both.
  ///
  /// This is *not* the release a listener hears — it only forgets the origin,
  /// so [addKeyReleaseListener] never fires and a test that drives it will see
  /// no [TvKeyRelease] at all. Use [debugAnnounceKeyRelease] for that. The
  /// README said otherwise for a release and a half.
  @visibleForTesting
  void debugForgetKeySource(LogicalKeyboardKey key) {
    _keyOrigins.remove(key.keyId);
  }

  /// State the engine this test is pretending to run against.
  ///
  /// In production this is learned from the `configure` handshake, and
  /// answering that handshake from a test means knowing the reply's wire
  /// format — which is internal to this package and free to change. This is the
  /// supported way in, and it needs no channel and no [debugInit].
  ///
  /// It also marks the handshake as landed — which is what makes a stated null
  /// mean "answered with nothing" rather than "ask again later" — and it
  /// supersedes any `configure` push already in flight. Without that, a reply
  /// arriving later, from an app's own [init] in `initState` or from a mock
  /// handler answering null, would overwrite the engine the test stated and
  /// flip the getters back with nothing said.
  ///
  /// Passing null is the engine that answered the handshake with nothing, which
  /// is not the same as no handshake: the getters then report `false` rather
  /// than null, because the question has been settled. [debugReset] puts it
  /// back to unknown.
  @visibleForTesting
  void debugAnnounceCapabilities(TvRemoteCapabilities? capabilities) {
    _capabilities = capabilities;
    // The handshake landed. Without this a null above would read as "ask again
    // later", which is the one conflation these getters exist to prevent.
    _configEverAcknowledged = true;
    _handshakeDeclaredDead = false;
    // Retire anything in flight. The push loop re-checks the generation before
    // it writes, so bumping it is what stops a late reply from replacing the
    // engine a test just stated.
    _configPushGeneration++;
    _configTimeoutTimer?.cancel();
    _configTimeoutTimer = null;
  }

  /// Test-only: release [key] the way native does — drop the origin *and* tell
  /// the release listeners, with the origin the hold began with.
  ///
  /// [synthetic] is the tri-state the whole feature is about, and it takes no
  /// wire value because the wire format is this package's business:
  ///
  /// - `false` (the default) — the viewer let go;
  /// - `true` — the plugin released it;
  /// - `null` — the engine named no reason, which is the third answer, and the
  ///   one [TvKeyRelease.wasSynthetic] and [TvKeyRelease.wasUserRelease] both
  ///   report false for.
  ///
  /// [reasonName] stands in for an engine newer than this package naming
  /// something it has never heard of — the case [synthetic] cannot express,
  /// because by definition there is no flag for it.
  @visibleForTesting
  void debugAnnounceKeyRelease(
    LogicalKeyboardKey key, {
    bool? synthetic = false,
    String? reasonName,
  }) {
    assert(
      reasonName == null || synthetic == false,
      'reasonName $reasonName and synthetic $synthetic disagree',
    );
    final String? reason = reasonName ??
        (synthetic == null
            ? null
            : synthetic
                ? TvRemoteProtocol.releasedSynthetic
                : TvRemoteProtocol.releasedUser);
    final TvKeyOrigin? origin = _keyOrigins.remove(key.keyId);
    _notifyKeyRelease(key.keyId, reason, origin);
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
      final TvKeyOrigin? origin = _keyOrigins.remove(keyId);
      if (down == false) {
        _notifyKeyRelease(
            keyId, message[TvRemoteProtocol.fieldReleased], origin);
      } else {
        // Dropping the entry on *any* non-true `down` is deliberate, but
        // announcing a release on one is not: `false` is the up marker this
        // protocol defines, and anything else is a message this version cannot
        // read. Native writing `@(1)` instead of `@YES` is one character and sends
        // every key *down* down this branch, so firing release listeners on it
        // commits a hold at the instant it begins.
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
      // Verbatim, including a name this version cannot resolve: the entry is
      // recorded either way, because dropping it would take the actuation with
      // it and that half still answers. Storing the name rather than the
      // resolved source is what lets an app report which source a newer engine
      // announced instead of only that it could not be named. Recording it
      // also clears any stale source left by an earlier down, which is the
      // half that must not persist.
      sourceName: source as String?,
      touchInFlight:
          _touchInFlightFromWire(message[TvRemoteProtocol.fieldActuation]),
    );
  }

  /// Tell every release listener that [keyId] came up, and why.
  ///
  /// Called from the same branch that drops the origin, so the two can never
  /// disagree about whether a key was released.
  ///
  /// `wasSynthetic` still reads false for an unreadable reason — the fail-open
  /// direction — but the reason is now reported, which it was not. The caller's
  /// malformed-`down` report never covered it: `down` is *legitimately* false
  /// on an up, so that branch cannot fire for a well-formed release carrying a
  /// broken reason. Reported above the empty-listener check, or the drift goes
  /// unnoticed in any app that has not registered a listener yet.
  void _notifyKeyRelease(int keyId, Object? reason, TvKeyOrigin? origin) {
    if (reason != null && reason is! String) {
      _reportMalformedAnnouncement(TvRemoteProtocol.fieldReleased, reason);
    }
    if (_keyReleaseListeners.isEmpty) {
      return;
    }
    final TvKeyRelease release = TvKeyRelease(
      key: LogicalKeyboardKey(keyId),
      reasonName: reason is String ? reason : null,
      origin: origin,
    );
    // Iterate over a snapshot — a listener that calls addKeyReleaseListener or
    // removeKeyReleaseListener from inside the callback would otherwise mutate
    // the list being walked. Wrap each call so one bad listener cannot poison
    // the rest: both other fan-outs in this file do, and this one had copied
    // the snapshot without the guard. A listener that throws here is the likely
    // case rather than the unlikely one, because a synthetic release arrives
    // exactly when a view is going away — which is when `setState` after
    // `dispose` happens.
    for (final TvKeyReleaseListener listener
        in List.of(_keyReleaseListeners)) {
      try {
        listener(release);
      } catch (error, stack) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'flutter_tvos',
          context: ErrorDescription(
            'while dispatching a key release (${release.key.debugName}, '
            'reason: ${release.reasonName}). Listeners registered after this '
            'one still ran.',
          ),
        ));
      }
    }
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
    // Per field, not per controller. One latch meant a malformed `logical` at
    // startup consumed the report, and a later stream of malformed `source`
    // values — a different disagreement with a different fix — said nothing.
    if (!_malformedFieldsReported.add(field)) {
      return;
    }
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

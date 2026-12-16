// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// Single source of truth for the wire protocol shared with the native
/// `FlutterTvRemotePlugin` (engine-side).
///
/// Every literal here MUST match the corresponding `extern NSString*`
/// constant declared in
/// `engine/src/flutter/shell/platform/darwin/ios/framework/Source/FlutterTvRemoteProtocol.h`
/// and defined in `FlutterTvRemoteProtocol.mm`.
///
/// `protocol_drift_test.dart` (Dart) and `testProtocolConstants_*` XCTests
/// (native) both pin the wire values, so any rename of one side without
/// matching the other will fail in CI before reaching runtime.
abstract final class TvRemoteProtocol {
  // ---- Channel names ----

  /// Method channel for `configure` (Dart → native).
  static const String buttonChannelName = 'flutter/tv_remote';

  /// Basic message channel for touch / D-pad / click events
  /// (native → Dart).
  static const String touchesChannelName = 'flutter/tv_remote_touches';

  // ---- Touch phase wire strings ----

  /// Touchpad finger placed.
  static const String phaseStarted = 'started';

  /// Touchpad finger moved.
  static const String phaseMove = 'move';

  /// Touchpad finger lifted normally.
  static const String phaseEnded = 'ended';

  /// Gesture cancelled by the system.
  static const String phaseCancelled = 'cancelled';

  /// D-pad position update from `GCMicroGamepad`.
  static const String phaseLoc = 'loc';

  /// Touchpad pressed in (physical click — start).
  static const String phaseClickStart = 'click_s';

  /// Touchpad released (physical click — end).
  static const String phaseClickEnd = 'click_e';

  // ---- Configure dictionary keys (Dart → native via `configure` method) ----

  /// Consumed by this package's own `SwipeDetector`, which measures short and
  /// fast swipes from the raw touch stream. It crosses the wire because the
  /// whole configure dictionary does; nothing native reads it.
  static const String cfgShortSwipeThreshold = 'shortSwipeThreshold';

  /// As [cfgShortSwipeThreshold]: Dart-side, and sent for completeness.
  static const String cfgFastSwipeThreshold = 'fastSwipeThreshold';
  static const String cfgDpadDeadZone = 'dpadDeadZone';
  static const String cfgContinuousSwipeMoveThreshold =
      'continuousSwipeMoveThreshold';
  static const String cfgKeyRepeatInitialDelayMs = 'keyRepeatInitialDelayMs';
  static const String cfgKeyRepeatIntervalMs = 'keyRepeatIntervalMs';

  // ---- Key provenance (native → Dart) ----

  /// Message type naming where a synthesised key came from.
  ///
  /// A down is sent immediately *before* its key — after it the answer is
  /// useless, `Focus.onKeyEvent` having already run — and carries
  /// [fieldLogical], [fieldDown], [fieldSource] and [fieldActuation]. The up
  /// is sent *after* its key, so a `KeyUpEvent` handler can still read the
  /// entry, and carries only [fieldLogical] and [fieldDown].
  ///
  /// Repeats send nothing: the entry stands until the up. See
  /// [TvRemoteController.originOf].
  static const String messageTypeKey = 'key';

  // ---- Message field names ----
  //
  // Spelled here rather than inline at each lookup so a rename cannot pass
  // both test suites while the two ends disagree.

  /// Which kind of message this is: a touch phase, or [messageTypeKey].
  static const String fieldType = 'type';

  /// The `LogicalKeyboardKey.keyId` the message is about.
  static const String fieldLogical = 'logical';

  /// Whether the key went down (true) or came up (false).
  static const String fieldDown = 'down';

  /// Which input surface produced the key. Down only.
  static const String fieldSource = 'source';

  /// Whether a touch was in flight when the key was made. Down only.
  static const String fieldActuation = 'actuation';

  /// Touch position, normalised to [-1.0, 1.0]. Touch phases only.
  static const String fieldX = 'x';

  /// As [fieldX], on the other axis.
  static const String fieldY = 'y';

  /// A swipe across the touch surface.
  static const String keySourceSwipe = 'swipe';

  /// A click of the touch surface, pressed in.
  static const String keySourceClick = 'click';

  /// A physical button: the outer ring, Menu, Play/Pause.
  static const String keySourcePress = 'press';

  /// Not the remote — Siri, Control Centre or the Now Playing controls,
  /// which arrive natively as `MPRemoteCommand`.
  static const String keySourceMedia = 'media';

  // ---- Key actuation ----
  //
  // One measurable thing: whether a touch was in flight on the remote's
  // surface when the key was made. Not a second spelling of the source — it
  // earns its place on [keySourceClick], where a press of the touch surface
  // and a game controller's button arrive as the same key.

  /// A touch was in flight when the key was made.
  static const String actuationTouch = 'touch';

  /// None was.
  static const String actuationMechanical = 'mechanical';

  // ---- Release reason (native → Dart) ----
  //
  // On an up only: a down has no release to describe. Something a consumer
  // cannot reconstruct, which is why it is on the wire — see
  // [TvRemoteController.addKeyReleaseListener].

  /// Why the key was released. Up only.
  static const String fieldReleased = 'released';

  /// The user let go: the finger left the surface, the button came back up,
  /// the swipe's touch ended.
  static const String releasedUser = 'user';

  /// Nothing the user did ended this hold. The plugin released the key
  /// because the input was taken away from it — the view controller going
  /// away, or assistive navigation taking the touch surface mid-drag — and
  /// the key would still be down otherwise.
  static const String releasedSynthetic = 'synthetic';

  // ---- Capability reply (native → Dart, in answer to `configure`) ----
  //
  // The only way to tell an engine that does not announce provenance from a
  // key that was not this plugin's. See [TvRemoteCapabilities].

  /// Integer that goes up when the wire changes in a way a consumer must
  /// notice.
  static const String replyProtocol = 'protocol';

  /// The capabilities this engine build has, named individually so a
  /// consumer can ask the question it has rather than deduce it from an
  /// ordering.
  static const String replyFeatures = 'features';

  /// This engine announces [messageTypeKey] with [fieldSource].
  static const String featureKeySources = 'keySources';

  /// Its key announcements carry [fieldActuation].
  static const String featureKeyActuation = 'keyActuation';

  /// Its ups carry [fieldReleased].
  static const String featureReleaseReason = 'releaseReason';

  // ---- Method names ----

  /// Single supported method on the button channel today.
  static const String methodConfigure = 'configure';
}

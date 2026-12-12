// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/services.dart' show LogicalKeyboardKey;

/// The keys the native plugin can produce, grouped by what they mean.
///
/// These say what a key *means*, which is necessary and not sufficient: for
/// anything a touch can produce, membership has to be read together with
/// where the key came from. An arrow is in [directional] whether a finger
/// brushed the touch surface or a thumb clicked it, and acting on the first
/// is what makes a channel change by itself. Ask
/// [TvRemoteController.sourceOf] as well — or let
/// [TvKeyFilter.ignoringSwipes] ask for you.
///
/// Every member here is a key this plugin actually sends, pinned against the
/// engine's own encoding table by `tv_keys_test.dart`. Keys it does not send
/// are deliberately absent, however plausible they look: a group is a promise
/// about this plugin's output, not a list of keys a TV might have.
///
/// Unmodifiable and `final` rather than `const`: a const set cannot hold a
/// type that overrides `==`, which [LogicalKeyboardKey] does, because
/// canonicalising the set at compile time would need an equality the compiler
/// can decide for itself. Mutating one of these throws instead.
abstract final class TvKeys {
  /// The four arrows, from the outer ring, a D-pad, or a swipe.
  ///
  /// The one group a swipe can reach, and so the one that needs provenance.
  static final Set<LogicalKeyboardKey> directional =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  });

  /// "Activate what is focused."
  ///
  /// Only [LogicalKeyboardKey.enter], and that is not an oversight.
  /// [LogicalKeyboardKey.select] never arrives: the plugin resolves both a
  /// clickpad press and the physical Select button to `enter`, to match what
  /// Flutter's own Android and Tizen bindings activate a widget with. A
  /// handler bound to `select` would never fire.
  static final Set<LogicalKeyboardKey> select =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.enter,
  });

  /// "Go back."
  ///
  /// Both keys, because which one Menu arrives as depends on the engine the
  /// app is running against. Every tvOS engine up to and including Flutter
  /// 3.44.8 encodes Menu as [LogicalKeyboardKey.escape]; from 3.50.2 it
  /// encodes as [LogicalKeyboardKey.goBack], Android TV's `KEYCODE_BACK`, so
  /// that one binding serves both platforms. This package supports both, and
  /// cannot tell from Dart which engine it got, so a group that named only one
  /// would leave Back dead on half the fleet.
  ///
  /// The cost is that an app binding Escape for desktop keyboards shares a
  /// binding with Menu on a TV. That is the lesser evil of the two, and
  /// [TvRemoteController.sourceOf] tells the two apart when it matters: Menu
  /// carries [TvKeySource.press], a keyboard carries nothing.
  static final Set<LogicalKeyboardKey> back =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.escape,
  });

  /// The one key that means "toggle play and pause".
  ///
  /// [LogicalKeyboardKey.mediaPlay] and [LogicalKeyboardKey.mediaPause] are
  /// deliberately **not** here, and putting them here is a bug waiting to
  /// happen. They are directional, and `MPRemoteCommandCenter` sends the
  /// directional ones: "Siri, pause" arrives as `mediaPause`, so an app that
  /// treats it as a toggle starts playback on being asked to stop. They live
  /// in [transport], where their direction is the caller's to read.
  static final Set<LogicalKeyboardKey> playToggle =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.mediaPlayPause,
  });

  /// Every transport key the plugin sends, toggling and directional alike.
  ///
  /// Use it to recognise a transport key; use [playToggle] to act on one.
  static final Set<LogicalKeyboardKey> transport =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaStop,
    LogicalKeyboardKey.mediaFastForward,
    LogicalKeyboardKey.mediaRewind,
  });

  /// Page up and page down, from the remote's page buttons.
  static final Set<LogicalKeyboardKey> paging =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
  });
}

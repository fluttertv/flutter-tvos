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
  /// clickpad press and the physical Select button to `enter`, which is what
  /// Flutter's Darwin keymap — the pipeline these key events travel — encodes
  /// those codes as. A handler bound to `select` would never fire.
  ///
  /// This is the one group that cannot be the single binding for a mixed
  /// fleet, and it is worth stating plainly because [back] can. Android TV's OK
  /// button is `KEYCODE_DPAD_CENTER`, which Flutter's Android binding encodes
  /// as [LogicalKeyboardKey.select] — not `enter`. An app shipping on both
  /// fleets has to accept that key alongside this group. It is deliberately not
  /// a member: every key here is one *this* plugin sends, and `tv_keys_test`
  /// pins that in both directions, so widening the group would make the
  /// promise false exactly where an app is most likely to trust it.
  static final Set<LogicalKeyboardKey> select =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.enter,
  });

  /// "Go back."
  ///
  /// One key, because Menu reaches Flutter as one: the engine encodes it as
  /// [LogicalKeyboardKey.goBack], Android TV's `KEYCODE_BACK`, so a single
  /// binding serves both platforms. An engine old enough not to send that
  /// sends no key for Menu at all — only `popRoute` — so there is no second
  /// key for this group to carry. The README's "Menu and Back" has the
  /// boundary.
  ///
  /// [LogicalKeyboardKey.escape] is deliberately **not** a member, for the
  /// reason [select] gives about widening a group: every key here is one *this*
  /// plugin sends, and no released engine has ever sent `escape` for Menu —
  /// checked against every archived patch set and against the engine build
  /// flutter-tvos 1.12.1 shipped, which is the only release the belief could
  /// have come from. Its encoding table did carry a row mapping the name to
  /// Escape, which is where it came from; nothing could reach that row, since
  /// no press type produces the name, and it has since been removed.
  /// Including it would make a desktop keyboard's Escape mean Back in a
  /// codebase shared with one, and match nothing this remote produces.
  static final Set<LogicalKeyboardKey> back =
      Set<LogicalKeyboardKey>.unmodifiable(<LogicalKeyboardKey>{
    LogicalKeyboardKey.goBack,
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

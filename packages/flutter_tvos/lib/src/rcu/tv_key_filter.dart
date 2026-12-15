// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/widgets.dart';

import 'tv_remote_controller.dart';

/// Wraps a key handler so it only runs for keys of a chosen provenance.
///
/// The problem it solves: a swipe across the touch surface and a click of the
/// clickpad produce the same arrow key, so a screen that changes channel on
/// an arrow changes channel when a thumb brushes the remote. Wrapping the
/// handler is the smallest fix — the screen keeps the handler it already
/// wrote, and the arrow it should ignore never reaches it.
///
/// ```dart
/// Focus(
///   onKeyEvent: TvKeyFilter.ignoringSwipes((FocusNode node, KeyEvent event) {
///     if (event is! KeyDownEvent) return KeyEventResult.ignored;
///     if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
///       nextChannel();
///       return KeyEventResult.handled;
///     }
///     return KeyEventResult.ignored;
///   }),
///   child: player,
/// )
/// ```
///
/// Two things it deliberately does not do.
///
/// It builds no widget and no [FocusNode]. A helper that wrapped your subtree
/// in its own [Focus] would insert a focus stop where you did not ask for one
/// and would swallow arrows on the way past; this is a function you install on
/// the [Focus] you already have, so the focus tree is unchanged.
///
/// It does not consume the keys it filters out. A filtered key returns
/// [KeyEventResult.ignored], so it carries on to the rest of the handler chain
/// and still moves focus through the traversal. That is the intent: the swipe
/// should still move the selection, it just should not change the channel.
///
/// With [Shortcuts] rather than [Focus.onKeyEvent] there is nothing to wrap,
/// and asking inside the [Action] does not work: [Action.invoke] is given no
/// [KeyEvent], and an [Intent] bound to two keys cannot say which one fired.
/// Override [ShortcutManager.handleKeypress], which still has the event, and
/// return [KeyEventResult.ignored] for the keys you filter out. The README
/// has the subclass.
abstract final class TvKeyFilter {
  /// Passes every key to [onKeyEvent] except those the plugin attributed to a
  /// swipe across the touch surface.
  ///
  /// A key the plugin never announced — from a hardware keyboard, or any key
  /// at all when the native handshake has not completed — has no provenance
  /// to judge and is passed through. Filtering those out instead would make
  /// an unconfigured plugin look like a dead app.
  static FocusOnKeyEventCallback ignoringSwipes(
    FocusOnKeyEventCallback onKeyEvent,
  ) {
    return where(
      (TvKeyOrigin? origin, KeyEvent event) =>
          origin?.source != TvKeySource.swipe,
      onKeyEvent,
    );
  }

  /// Passes a key to [onKeyEvent] only when [test] accepts it.
  ///
  /// [test] receives the origin and the event, because on this remote almost
  /// no useful filter can be written from the origin alone. One physical
  /// surface produces several kinds of input: a click near the edge of the
  /// touch pad arrives as a horizontal arrow, Select arrives as `enter` from
  /// both the pad and a game controller, and Menu arrives as `goBack` from the
  /// remote's own button — and from a keyboard's Escape or a controller's B if
  /// tvOS reports those as Menu, which this package has not measured. A screen
  /// that wants to ignore
  /// swipe-derived arrows while still accepting a swipe-derived Select — the
  /// ordinary shape of the accidental-actuation fix — needs to know which key
  /// it is judging.
  ///
  /// The origin is null for a key this plugin did not announce, and has a null
  /// `source` for one it announced under a name this version of the package
  /// does not know. The second still reports [TvKeyOrigin.touchInFlight] and
  /// [TvKeyOrigin.sourceName], which is usually the question being asked.
  ///
  /// Both are read at the moment the key is delivered, which is why this has to
  /// be a wrapper and not a filtered stream: the entry it reads is dropped when
  /// the key comes up.
  ///
  /// ```dart
  /// // Ignore a swipe that drifted into an arrow, but never a deliberate
  /// // Select, however it was actuated.
  /// TvKeyFilter.where(
  ///   (TvKeyOrigin? origin, KeyEvent event) =>
  ///       origin?.source != TvKeySource.swipe ||
  ///       !TvKeys.directional.contains(event.logicalKey),
  ///   myHandler,
  /// )
  /// ```
  static FocusOnKeyEventCallback where(
    bool Function(TvKeyOrigin? origin, KeyEvent event) test,
    FocusOnKeyEventCallback onKeyEvent,
  ) {
    return (FocusNode node, KeyEvent event) {
      final TvKeyOrigin? origin =
          TvRemoteController.instance.originOf(event.logicalKey);
      final bool pass;
      try {
        pass = test(origin, event);
      } catch (error, stack) {
        // An exception out of here does not just lose this filter. Flutter's
        // FocusManager calls onKeyEvent with no try/catch of its own, so a
        // throw unwinds past every ancestor Focus and Shortcuts node to the top
        // of the chain: directional traversal stops for that event, and on a
        // held arrow at the repeat interval the remote looks dead while the log
        // fills. `origin!.source` on a key with no origin is all it takes.
        //
        // Falls through to the app's own handler rather than swallowing the
        // key, which is the fail-open direction this package argues for
        // everywhere else: a filter that cannot decide must not be the reason a
        // deliberate press does nothing.
        FlutterError.reportError(FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'flutter_tvos',
          context: ErrorDescription(
            'while testing a TvKeyFilter predicate for '
            '${event.logicalKey.debugName}. The key was passed to the wrapped '
            'handler unfiltered.',
          ),
        ));
        return onKeyEvent(node, event);
      }
      if (!pass) {
        return KeyEventResult.ignored;
      }
      return onKeyEvent(node, event);
    };
  }
}

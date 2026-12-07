// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/widgets.dart'
    show
        BuildContext,
        EdgeInsets,
        // ListView, SafeArea and ScrollView are shown for the dartdoc links
        // below -- they are what this widget exists to explain -- not because
        // any code here constructs one.
        ListView,
        MediaQuery,
        MediaQueryData,
        SafeArea,
        ScrollView,
        StatelessWidget,
        Widget;

/// The title-safe insets UIKit reports on tvOS, in logical pixels.
///
/// 80 on the left and right, 60 on the top and bottom, in points — which on
/// tvOS are Flutter's logical pixels, so these are the same numbers
/// [MediaQuery.paddingOf] returns there.
///
/// Measured, not derived: EdgeInsets(80.0, 60.0, 80.0, 60.0) with a device
/// pixel ratio of 1.0 against a 1920x1080 window, on the simulator at tvOS 18.5
/// and 26.5. Whether every model lays out at that size — a 4K output in
/// particular — was not checked on a device, so re-measure before relying on
/// the constant for one that might not.
///
/// Android TV reports nothing equivalent (its guidance is for the app to inset
/// about 5% itself), so a layout shared between the two platforms gets this
/// band applied on tvOS only. Use the constant to apply the inset deliberately
/// where the design wants it, after removing it from [MediaQuery] with
/// [TvOSRemoveTitleSafePadding]:
///
/// ```dart
/// Padding(padding: kTvOSTitleSafeInsets, child: ...)
/// ```
const EdgeInsets kTvOSTitleSafeInsets = EdgeInsets.symmetric(
  horizontal: 80.0,
  vertical: 60.0,
);

/// Reports zero padding to [child]'s subtree, so widgets that consume
/// [MediaQueryData.padding] stop applying the tvOS title-safe band.
///
/// [SafeArea] stops adding the reported padding underneath this widget, and so
/// does the automatic padding a [ScrollView] applies when its own `padding` is
/// null — which is what puts an unexpected band at the two ends of a [ListView]
/// on tvOS and nowhere else.
///
/// It defers to [MediaQuery.removePadding], so [MediaQueryData.viewPadding] is
/// reduced by the padding that was removed rather than zeroed outright, and
/// [MediaQueryData.viewInsets] is untouched, so a keyboard still reports its
/// height. On tvOS padding and viewPadding are equal and both end up zero, so
/// [SafeArea] really is a no-op there. Elsewhere a
/// `SafeArea(maintainBottomViewPadding: true)` still honours whatever
/// viewPadding exceeds padding — the keyboard case.
///
/// Install it once above the app's content and apply
/// [kTvOSTitleSafeInsets] where the design actually calls for it:
///
/// ```dart
/// MaterialApp(
///   builder: (context, child) =>
///       TvOSRemoveTitleSafePadding(child: child!),
///   home: ...,
/// )
/// ```
///
/// It is not a no-op on other platforms. Where insets are genuinely reported —
/// the notch and home indicator on iPhone, the status and navigation bars on
/// Android — this removes those too and puts content under them. In a codebase
/// shared with those platforms, install it on tvOS only:
///
/// ```dart
/// builder: (context, child) => TvOSInfo.isTvOS
///     ? TvOSRemoveTitleSafePadding(child: child!)
///     : child!,
/// ```
class TvOSRemoveTitleSafePadding extends StatelessWidget {
  /// Creates a widget that reports zero padding to [child].
  const TvOSRemoveTitleSafePadding({required this.child, super.key});

  /// The subtree that should see zero padding.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Always wrapping, with no early return for the already-zero case: the
    // shape of the built subtree is part of the contract. Returning a bare
    // `child` in one case and a MediaQuery in the other changes the root's
    // runtimeType, and Element.updateChild then unmounts and re-inflates
    // everything below it, losing scroll positions, controllers and in-flight
    // animations on any transition into or out of all-zero insets.
    return MediaQuery.removePadding(
      context: context,
      removeLeft: true,
      removeTop: true,
      removeRight: true,
      removeBottom: true,
      child: child,
    );
  }
}

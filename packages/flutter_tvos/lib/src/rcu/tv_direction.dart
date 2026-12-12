// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/services.dart' show LogicalKeyboardKey;

/// One of the four directions focus can move on a TV.
///
/// Named for the direction and not for what produced it. A swipe across the
/// touch surface and a horizontally biased click of the clickpad produce the
/// very same value here, and telling those two apart is
/// [TvRemoteController.sourceOf]'s job rather than this type's — which is
/// exactly what the old name, `SwipeDirection`, got wrong.
enum TvDirection {
  /// Towards the left edge of the screen.
  left(LogicalKeyboardKey.arrowLeft),

  /// Towards the right edge.
  right(LogicalKeyboardKey.arrowRight),

  /// Up.
  up(LogicalKeyboardKey.arrowUp),

  /// Down.
  down(LogicalKeyboardKey.arrowDown);

  const TvDirection(this.arrowKey);

  /// The arrow key that moves focus in this direction.
  final LogicalKeyboardKey arrowKey;
}

/// The old name for [TvDirection].
///
/// A type alias, so every use of the old name keeps working — as a variable
/// or parameter type, a type argument, a const value, a switch subject. The
/// name is the only thing that changed.
@Deprecated(
  'Use TvDirection. A swiped arrow and a clicked arrow are the same value '
  'here, so naming the type after the swipe described only one of them.',
)
typedef SwipeDirection = TvDirection;

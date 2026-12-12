// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/src/rcu/tv_direction.dart';

void main() {
  group('TvDirection', () {
    test('each direction carries the arrow that moves focus that way', () {
      expect(TvDirection.left.arrowKey, LogicalKeyboardKey.arrowLeft);
      expect(TvDirection.right.arrowKey, LogicalKeyboardKey.arrowRight);
      expect(TvDirection.up.arrowKey, LogicalKeyboardKey.arrowUp);
      expect(TvDirection.down.arrowKey, LogicalKeyboardKey.arrowDown);
    });

    test('the old name still works in every position it was used in', () {
      // A rename behind a type alias is only free if the old name keeps
      // working everywhere it appeared — as a type annotation, a type
      // argument, a const value, and the subject of a switch. Checked rather
      // than assumed, because "it is just a typedef" is how a rename breaks
      // somebody's build on the next pub upgrade.
      //
      // Falsified at compile time rather than by an assertion, which is the
      // only way an alias can be: replacing the typedef with a duplicate enum
      // does not fail this test, it stops the file compiling with "a value of
      // type 'TvDirection' can't be assigned to a variable of type
      // 'SwipeDirection'". The positions below are what provoke that.

      // ignore: deprecated_member_use_from_same_package
      const SwipeDirection asConstValue = SwipeDirection.right;
      // ignore: deprecated_member_use_from_same_package
      final List<SwipeDirection> asTypeArgument = <SwipeDirection>[
        asConstValue,
      ];
      // ignore: deprecated_member_use_from_same_package
      final SwipeDirection fromSwitch = switch (asConstValue) {
        TvDirection.right => TvDirection.right,
        _ => TvDirection.left,
      };

      expect(asConstValue, TvDirection.right);
      expect(identical(asConstValue, TvDirection.right), isTrue,
          reason: 'the alias must name the same enum, not a copy of it');
      expect(asTypeArgument.single.arrowKey, LogicalKeyboardKey.arrowRight);
      expect(fromSwitch, TvDirection.right);
      // ignore: deprecated_member_use_from_same_package
      expect(SwipeDirection.values, TvDirection.values);
    });
  });
}

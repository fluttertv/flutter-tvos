// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter_tvos/src/rcu/swipe_detector.dart';
import 'package:flutter_tvos/src/rcu/tv_direction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SwipeDetector', () {
    test('returns null before the short threshold is crossed', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      expect(detector.onMove(0.1, 0), isNull);
      expect(detector.onMove(0.2, 0), isNull);
    });

    test('emits Right when +X delta crosses threshold', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final event = detector.onMove(0.35, 0);
      expect(event, isNotNull);
      expect(event!.direction, TvDirection.right);
      expect(event.isFast, isFalse);
    });

    test('emits Left when -X delta crosses threshold', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final event = detector.onMove(-0.4, 0);
      expect(event!.direction, TvDirection.left);
    });

    test('emits Down/Up on Y delta when bigger than X delta', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final down = detector.onMove(0.1, 0.35);
      expect(down!.direction, TvDirection.down);

      detector.onStart(0, 0);
      final up = detector.onMove(0.1, -0.4);
      expect(up!.direction, TvDirection.up);
    });

    test('flags fast swipes when delta crosses fastThreshold', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final event = detector.onMove(0.6, 0);
      expect(event!.isFast, isTrue);
    });

    test('resets segment start after each emit (cumulative motion)', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      // First swipe
      final first = detector.onMove(0.35, 0);
      expect(first!.direction, TvDirection.right);
      // Another 0.35 from the new segment start should fire again
      final second = detector.onMove(0.7, 0);
      expect(second, isNotNull);
      expect(second!.direction, TvDirection.right);
    });

    test('onEnd clears active state', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      expect(detector.isActive, isTrue);
      detector.onEnd();
      expect(detector.isActive, isFalse);
      // Move after end does not emit.
      expect(detector.onMove(0.5, 0), isNull);
    });

    test('ignores moves before onStart', () {
      final detector = SwipeDetector();
      expect(detector.onMove(0.5, 0), isNull);
    });

    test('reverses direction mid-touch emits two different arrows', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final right = detector.onMove(0.4, 0);
      expect(right!.direction, TvDirection.right);
      // After the first emit, segment start resets to (0.4, 0). Moving
      // to (0.0, -0.4) produces dx=-0.4, dy=-0.4. |dx| == |dy|, so the
      // `absDx >= absDy` branch wins (horizontal), and dx < 0 → Left.
      final next = detector.onMove(0.0, -0.4);
      expect(next, isNotNull);
      expect(next!.direction, TvDirection.left);
    });

    test('zigzag: each segment picks its own axis', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final first = detector.onMove(0.35, 0);
      expect(first!.direction, TvDirection.right);
      // From (0.35, 0) move to (0.3, -0.35): dx=-0.05, dy=-0.35 → Up
      final second = detector.onMove(0.3, -0.35);
      expect(second!.direction, TvDirection.up);
    });

    test('barely crosses threshold fires at exactly threshold', () {
      final detector = SwipeDetector(shortThreshold: 0.3);
      detector.onStart(0, 0);
      // Just above threshold.
      final event = detector.onMove(0.3001, 0);
      expect(event, isNotNull);
      expect(event!.direction, TvDirection.right);
    });

    test('starts from corner with small motion stays below threshold', () {
      final detector = SwipeDetector();
      detector.onStart(-1, -1);
      // Small motion 0.1 in X → below threshold.
      expect(detector.onMove(-0.9, -1), isNull);
    });

    test('zero-distance move never emits', () {
      final detector = SwipeDetector();
      detector.onStart(0.5, 0.5);
      expect(detector.onMove(0.5, 0.5), isNull);
    });

    test('cumulative with axis change — each axis accumulates separately', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final right = detector.onMove(0.4, 0);
      expect(right!.direction, TvDirection.right);
      // After reset, segment starts at (0.4, 0). Moving to (0.5, -0.35):
      // dx=0.1, dy=-0.35 → Up dominant.
      final up = detector.onMove(0.5, -0.35);
      expect(up!.direction, TvDirection.up);
    });

    test('slow swipe (small delta, exact threshold) is not fast', () {
      final detector = SwipeDetector(shortThreshold: 0.3, fastThreshold: 0.5);
      detector.onStart(0, 0);
      final event = detector.onMove(0.3, 0);
      expect(event!.isFast, isFalse);
    });
  });

  group('Algorithm precision', () {
    test('extreme small threshold (0.01) emits on tiny motion', () {
      final detector =
          SwipeDetector(shortThreshold: 0.01, fastThreshold: 0.02);
      detector.onStart(0.5, 0.5);
      final event = detector.onMove(0.515, 0.5);
      expect(event, isNotNull);
      expect(event!.direction, TvDirection.right);
    });

    test('multi-segment continuous swipe of 5 moves emits multiple events',
        () {
      final detector =
          SwipeDetector(shortThreshold: 0.3, fastThreshold: 0.6);
      final events = <SwipeEvent>[];

      detector.onStart(0, 0);
      // Each move advances by 0.4 (above shortThreshold). After every
      // emit the segment start resets to current; so each subsequent
      // 0.4-step also crosses the threshold.
      for (final x in [0.4, 0.8, 1.2, 1.6, 2.0]) {
        final e = detector.onMove(x, 0);
        if (e != null) events.add(e);
      }
      expect(events.length, greaterThanOrEqualTo(2),
          reason: 'multi-segment swipe should emit at least 2 events');
      expect(events.every((e) => e.direction == TvDirection.right),
          isTrue);
    });

    test('alternating direction within same touch stream', () {
      final detector = SwipeDetector();
      detector.onStart(0, 0);
      final right = detector.onMove(0.4, 0);
      expect(right!.direction, TvDirection.right);
      // Now starting from (0.4, 0): swipe back left to (-0.1, 0),
      // dx = -0.5, large enough to emit Left.
      final left = detector.onMove(-0.1, 0);
      expect(left!.direction, TvDirection.left);
      expect(left.isFast, isTrue,
          reason: 'magnitude 0.5 reaches default fastThreshold 0.5');
    });
  });
}

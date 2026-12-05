// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/flutter_tvos.dart';

void main() {
  test('kTvOSTitleSafeInsets matches what UIKit reports on tvOS', () {
    // MediaQuery.padding measured on tvOS 18.5 and 26.5 at 1920x1080,
    // devicePixelRatio 1.0: EdgeInsets(80.0, 60.0, 80.0, 60.0).
    expect(kTvOSTitleSafeInsets.left, 80.0);
    expect(kTvOSTitleSafeInsets.right, 80.0);
    expect(kTvOSTitleSafeInsets.top, 60.0);
    expect(kTvOSTitleSafeInsets.bottom, 60.0);
  });

  group('TvOSRemoveTitleSafePadding', () {
    Widget wrap(
      WidgetTester tester,
      Widget child, {
      EdgeInsets padding = kTvOSTitleSafeInsets,
    }) {
      return MediaQuery(
        data: MediaQueryData.fromView(
          tester.view,
        ).copyWith(padding: padding, viewPadding: padding),
        child: Directionality(textDirection: TextDirection.ltr, child: child),
      );
    }

    testWidgets('reports zero padding to the subtree', (
      WidgetTester tester,
    ) async {
      late MediaQueryData inner;
      await tester.pumpWidget(
        wrap(
          tester,
          TvOSRemoveTitleSafePadding(
            child: Builder(
              builder: (BuildContext context) {
                inner = MediaQuery.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(inner.padding, EdgeInsets.zero);
      expect(inner.viewPadding, EdgeInsets.zero);
    });

    testWidgets('reduces viewPadding by what it removed, and leaves viewInsets',
        (
      WidgetTester tester,
    ) async {
      // The reason to defer to MediaQuery.removePadding rather than zero both
      // by hand. On tvOS padding and viewPadding are equal, so the two are
      // indistinguishable there; a phone with the keyboard up is where they
      // differ, and that is the shared-codebase case.
      const EdgeInsets phonePadding = EdgeInsets.only(top: 47.0);
      const EdgeInsets phoneViewPadding =
          EdgeInsets.only(top: 47.0, bottom: 34.0);
      const EdgeInsets keyboard = EdgeInsets.only(bottom: 300.0);

      late MediaQueryData inner;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(
            padding: phonePadding,
            viewPadding: phoneViewPadding,
            viewInsets: keyboard,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TvOSRemoveTitleSafePadding(
              child: Builder(
                builder: (BuildContext context) {
                  inner = MediaQuery.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );

      expect(inner.padding, EdgeInsets.zero);
      expect(
        inner.viewPadding,
        const EdgeInsets.only(bottom: 34.0),
        reason: 'viewPadding should lose only the padding that was removed',
      );
      expect(
        inner.viewInsets,
        keyboard,
        reason: 'the keyboard still has to report its height',
      );
    });

    testWidgets('leaves everything else in the MediaQuery alone', (
      WidgetTester tester,
    ) async {
      late MediaQueryData inner;
      await tester.pumpWidget(
        wrap(
          tester,
          TvOSRemoveTitleSafePadding(
            child: Builder(
              builder: (BuildContext context) {
                inner = MediaQuery.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      final MediaQueryData outer = MediaQueryData.fromView(tester.view);
      expect(inner.size, outer.size);
      expect(inner.devicePixelRatio, outer.devicePixelRatio);
      expect(inner.textScaler, outer.textScaler);
    });

    testWidgets('a SafeArea underneath it adds nothing', (
      WidgetTester tester,
    ) async {
      final Key inside = UniqueKey();
      await tester.pumpWidget(
        wrap(
          tester,
          TvOSRemoveTitleSafePadding(
            child: SafeArea(child: SizedBox.expand(key: inside)),
          ),
        ),
      );

      expect(tester.getTopLeft(find.byKey(inside)), Offset.zero);
      expect(tester.getSize(find.byKey(inside)), const Size(800.0, 600.0));
    });

    testWidgets("removes the band a ListView's own auto-padding would add", (
      WidgetTester tester,
    ) async {
      final Key firstItem = UniqueKey();

      Widget buildList(WidgetTester tester, {required bool removePadding}) {
        final Widget list = ListView(
          children: <Widget>[
            SizedBox(height: 100.0, key: firstItem),
            const SizedBox(height: 100.0),
          ],
        );
        return wrap(
          tester,
          removePadding ? TvOSRemoveTitleSafePadding(child: list) : list,
        );
      }

      // A ListView with a null `padding` consumes MediaQuery.padding along its
      // main axis as a SliverPadding inside the scroll view: the vertical 60
      // becomes a band above the first item, which is the band that shows up on
      // tvOS and on no other platform.
      await tester.pumpWidget(buildList(tester, removePadding: false));
      expect(tester.getTopLeft(find.byKey(firstItem)).dy, 60.0);

      await tester.pumpWidget(buildList(tester, removePadding: true));
      expect(tester.getTopLeft(find.byKey(firstItem)).dy, 0.0);
    });

    testWidgets('keeps the subtree alive when the padding changes', (
      WidgetTester tester,
    ) async {
      // The widget must not change the shape of the built subtree between the
      // zero and non-zero cases: Element.updateChild would unmount everything
      // below it, losing scroll positions and in-flight animations. tvOS
      // settles its window metrics after the first frame, so this transition
      // does happen in a real app.
      Widget build(EdgeInsets padding) {
        return wrap(
          tester,
          const TvOSRemoveTitleSafePadding(child: _Counter()),
          padding: padding,
        );
      }

      _Counter.initStateCalls = 0;
      await tester.pumpWidget(build(kTvOSTitleSafeInsets));
      expect(_Counter.initStateCalls, 1);

      await tester.pumpWidget(build(EdgeInsets.zero));
      expect(
        _Counter.initStateCalls,
        1,
        reason: 'the child was rebuilt from scratch',
      );

      await tester.pumpWidget(build(kTvOSTitleSafeInsets));
      expect(_Counter.initStateCalls, 1);
    });
  });
}

/// A child that records how often it was inflated from scratch.
class _Counter extends StatefulWidget {
  const _Counter();

  static int initStateCalls = 0;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  void initState() {
    super.initState();
    _Counter.initStateCalls++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

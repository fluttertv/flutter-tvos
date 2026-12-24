// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/flutter_tvos.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // Every case runs as iOS, which is what tvOS reports itself as, and iOS is
  // precisely the platform the Focus widget declines to register onFocus on.
  // Under the binding's default of android the framework registers a handler of
  // its own and the asserts below pass with the widget removed entirely, which
  // is how a version that did not work came out green.
  final TargetPlatformVariant tvos =
      TargetPlatformVariant.only(TargetPlatform.iOS);

  // The wrapper asks the operating system, and a test host is never tvOS. This
  // answers in its place, so a wrapper that stops asking fails either here or
  // in the cases about other platforms, which answer false.
  setUp(() => FlutterTvosPlatform.debugIsTvosOverride = true);
  tearDown(() => FlutterTvosPlatform.debugIsTvosOverride = null);

  /// Sends what the engine sends when the tvOS focus engine lands native focus
  /// on this node. Resolved through [WidgetTester.getSemantics] so that it names
  /// the same node the asserts do: a label finder matches the inner node a merge
  /// folded upward, which supports no actions at all.
  void sendFocusTo(WidgetTester tester, Finder finder) {
    final SemanticsNode node = tester.getSemantics(finder);
    node.owner!.performAction(node.id, SemanticsAction.focus);
  }

  Widget host(Widget body) =>
      MaterialApp(home: Scaffold(body: Column(children: <Widget>[body])));

  /// The lines [body] prints for a developer.
  Future<List<String>> printedBy(Future<void> Function() body) async {
    final List<String> lines = <String>[];
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => lines.add(message ?? '');
    try {
      await body();
    } finally {
      debugPrint = original;
    }
    return lines;
  }

  group('the recipe this package recommends', () {
    testWidgets('onFocus on a widget own Semantics needs no wrapper',
        (WidgetTester tester) async {
      final FocusNode tile = FocusNode(debugLabel: 'tile');
      addTearDown(tile.dispose);

      await tester.pumpWidget(host(
        Semantics(
          container: true,
          button: true,
          label: 'Tile',
          onFocus: tile.requestFocus,
          child: InkWell(
            focusNode: tile,
            onTap: () {},
            child: Column(children: <Widget>[
              const Text('Title'),
              IconButton(onPressed: () {}, icon: const Icon(Icons.more_horiz)),
            ]),
          ),
        ),
      ));

      // The documented alternative to the wrapper, and the reason the README
      // leads with it: the action lands on the node carrying the tap without a
      // merge, so the inner control keeps its own node.
      final SemanticsNode node =
          tester.getSemantics(find.bySemanticsLabel(RegExp('Tile')));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.focus), isTrue);
      expect(node.childrenCount, greaterThan(0));

      node.owner!.performAction(node.id, SemanticsAction.focus);
      await tester.pump();
      expect(tile.hasPrimaryFocus, isTrue);
    }, variant: tvos);
  });

  group('the wrapper, for a focusable you cannot edit', () {
    testWidgets('the focus action is registered on the node carrying the tap',
        (WidgetTester tester) async {
      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          child: ElevatedButton(onPressed: () {}, child: const Text('One')),
        ),
      ));

      final SemanticsData data =
          tester.getSemantics(find.text('One')).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.focus), isTrue);
    }, variant: tvos);

    testWidgets('the focus action moves Flutter focus to the wrapped widget',
        (WidgetTester tester) async {
      final FocusNode other = FocusNode(debugLabel: 'other');
      addTearDown(other.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: <Widget>[
            TvOSFollowFocusCursor(
              child: ElevatedButton(onPressed: () {}, child: const Text('One')),
            ),
            ElevatedButton(
              focusNode: other,
              onPressed: () {},
              child: const Text('Two'),
            ),
          ]),
        ),
      ));

      other.requestFocus();
      await tester.pump();
      expect(other.hasPrimaryFocus, isTrue);

      sendFocusTo(tester, find.text('One'));
      await tester.pump();

      // What the viewer is being read and what Select activates are now the
      // same widget, which is the whole point. hasPrimaryFocus and not hasFocus:
      // the latter is true for every ancestor, so it would stay green if a
      // descendant took focus instead -- this widget's own failure mode.
      expect(other.hasPrimaryFocus, isFalse);
      expect(Focus.of(tester.element(find.text('One'))).hasPrimaryFocus, isTrue);
    }, variant: tvos);

    testWidgets('the outermost focusable takes focus, not the deepest',
        (WidgetTester tester) async {
      final FocusNode card = FocusNode(debugLabel: 'card');
      final FocusNode inner = FocusNode(debugLabel: 'inner');
      addTearDown(card.dispose);
      addTearDown(inner.dispose);

      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          child: InkWell(
            focusNode: card,
            onTap: () {},
            child: Row(children: <Widget>[
              const Text('Card'),
              IconButton(
                focusNode: inner,
                onPressed: () {},
                icon: const Icon(Icons.more_horiz),
              ),
            ]),
          ),
        ),
      ));

      sendFocusTo(tester, find.text('Card'));
      await tester.pump();

      // FocusNode.descendants is post-order, so the first focusable in it is
      // the deepest one. Taking it would focus the icon while the merge has
      // put the card's announcement on the same node: the viewer hears the card
      // and Select presses the icon, which is the defect this widget removes.
      expect(card.hasPrimaryFocus, isTrue);
      expect(inner.hasPrimaryFocus, isFalse);
    }, variant: tvos);

    testWidgets('an explicit node is focused rather than the descendant found',
        (WidgetTester tester) async {
      final FocusNode chosen = FocusNode(debugLabel: 'chosen');
      addTearDown(chosen.dispose);

      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          focusNode: chosen,
          // The node belongs to the inner button while the outermost focusable
          // is the InkWell, so this separates the two branches: the fallback
          // would take the InkWell.
          child: InkWell(
            onTap: () {},
            child: Row(children: <Widget>[
              const Text('Card'),
              IconButton(
                focusNode: chosen,
                onPressed: () {},
                icon: const Icon(Icons.more_horiz),
              ),
            ]),
          ),
        ),
      ));

      sendFocusTo(tester, find.text('Card'));
      await tester.pump();
      expect(chosen.hasPrimaryFocus, isTrue);
    }, variant: tvos);
  });

  group('what it reports rather than swallowing', () {
    testWidgets('a child with nothing focusable in it', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          child: GestureDetector(onTap: () {}, child: const Text('Tile')),
        ),
      ));

      // A GestureDetector carries a tap, so the cursor lands and the engine
      // dispatches -- but it owns no focus node, so nothing can be focused. Left
      // silent this looks exactly like the bug the wrapper was added to fix, and
      // only ever happens with an assistive technology running.
      sendFocusTo(tester, find.text('Tile'));
      await tester.pump();
      expect(
        tester.takeException(),
        isA<StateError>().having((StateError e) => e.message, 'message',
            contains('no focusable descendant')),
      );
    }, variant: tvos);

    testWidgets('and a container with a focus node does not hide that',
        (WidgetTester tester) async {
      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          child: FocusTraversalGroup(
            child: GestureDetector(onTap: () {}, child: const Text('Tile')),
          ),
        ),
      ));

      sendFocusTo(tester, find.text('Tile'));
      await tester.pump();
      expect(
        tester.takeException(),
        isA<StateError>().having((StateError e) => e.message, 'message',
            contains('no focusable descendant')),
      );
    }, variant: tvos);

    testWidgets('an explicit node that is in no tree, and no deferred steal',
        (WidgetTester tester) async {
      final FocusNode detached = FocusNode(debugLabel: 'detached');
      final FocusNode other = FocusNode(debugLabel: 'other');
      addTearDown(detached.dispose);
      addTearDown(other.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: <Widget>[
            TvOSFollowFocusCursor(
              focusNode: detached,
              child: ElevatedButton(onPressed: () {}, child: const Text('One')),
            ),
            ElevatedButton(
              focusNode: other,
              onPressed: () {},
              child: const Text('Two'),
            ),
          ]),
        ),
      ));

      other.requestFocus();
      await tester.pump();
      sendFocusTo(tester, find.text('One'));
      await tester.pump();
      expect(
        tester.takeException(),
        isA<StateError>().having((StateError e) => e.message, 'message',
            contains('in no widget tree')),
      );

      // And the request must not have been deferred: -requestFocus on a detached
      // node sets _requestFocusWhenReparented, which would steal focus from the
      // viewer whenever something finally attaches it.
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: <Widget>[
            ElevatedButton(
              focusNode: detached,
              onPressed: () {},
              child: const Text('Later'),
            ),
          ]),
        ),
      ));
      await tester.pump();
      expect(detached.hasPrimaryFocus, isFalse);
    }, variant: tvos);
  });

  group('an ancestor that keeps focus out is a decision, not a defect', () {
    // Both make every node below them refuse focus while its tap stays in the
    // semantics tree, so the cursor can still land there and the engine asks.
    final Map<String, Widget Function(bool, Widget)> ways =
        <String, Widget Function(bool, Widget)>{
      'ExcludeFocus': (bool keepOut, Widget child) =>
          ExcludeFocus(excluding: keepOut, child: child),
      // What a route's scope is while the route is on its way out.
      'a scope that cannot request focus': (bool keepOut, Widget child) =>
          FocusScope(canRequestFocus: !keepOut, child: child),
    };

    for (final MapEntry<String, Widget Function(bool, Widget)> way
        in ways.entries) {
      testWidgets('${way.key} is not reported and does not use up the report',
          (WidgetTester tester) async {
        final FocusNode button = FocusNode(debugLabel: 'button');
        addTearDown(button.dispose);
        Widget app({required bool keepOut, required Widget child}) => host(
              way.value(keepOut, TvOSFollowFocusCursor(child: child)),
            );
        final Widget focusable = ElevatedButton(
          focusNode: button,
          onPressed: () {},
          child: const Text('One'),
        );

        await tester.pumpWidget(app(keepOut: true, child: focusable));
        final List<String> printed = await printedBy(() async {
          for (int landing = 0; landing < 2; landing++) {
            sendFocusTo(tester, find.text('One'));
            await tester.pump();
          }
        });
        expect(tester.takeException(), isNull);
        expect(button.hasPrimaryFocus, isFalse);
        // A developer who excluded the control and left its semantics is told,
        // once. A route on its way out is no reason to say anything.
        expect(
          printed,
          way.key == 'ExcludeFocus'
              ? <Matcher>[
                  allOf(contains('ExcludeFocus keeps focus out'),
                      contains('ExcludeSemantics')),
                ]
              : isEmpty,
        );

        // Lifted again, the same wrapper works.
        await tester.pumpWidget(app(keepOut: false, child: focusable));
        sendFocusTo(tester, find.text('One'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(button.hasPrimaryFocus, isTrue);

        // And it still has its one report for a child that really owns no node.
        await tester.pumpWidget(app(
          keepOut: false,
          child: GestureDetector(onTap: () {}, child: const Text('Tile')),
        ));
        sendFocusTo(tester, find.text('Tile'));
        await tester.pump();
        expect(
          tester.takeException(),
          isA<StateError>().having((StateError e) => e.message, 'message',
              contains('no focusable descendant')),
        );
      }, variant: tvos);
    }
  });

  group('a child whose own node takes no focus is not one that has none', () {
    // A tile with focus the app manages itself. A GestureDetector, which the
    // report blames, is nowhere in it.
    final Map<String, (Widget, String)> children = <String, (Widget, String)>{
      'ExcludeFocus around the control': (
        ExcludeFocus(child: InkWell(onTap: () {}, child: const Text('One'))),
        'ExcludeFocus keeps focus out',
      ),
      'canRequestFocus: false': (
        InkWell(
          canRequestFocus: false,
          onTap: () {},
          child: const Text('One'),
        ),
        'canRequestFocus set to false',
      ),
    };

    for (final MapEntry<String, (Widget, String)> child in children.entries) {
      testWidgets(child.key, (WidgetTester tester) async {
        await tester.pumpWidget(
          host(TvOSFollowFocusCursor(child: child.value.$1)),
        );
        final List<String> printed = await printedBy(() async {
          sendFocusTo(tester, find.text('One'));
          await tester.pump();
        });
        expect(tester.takeException(), isNull);
        expect(printed, <Matcher>[contains(child.value.$2)]);

        // The report is still there for a child that really has no node.
        await tester.pumpWidget(host(
          TvOSFollowFocusCursor(
            child: GestureDetector(onTap: () {}, child: const Text('Tile')),
          ),
        ));
        sendFocusTo(tester, find.text('Tile'));
        await tester.pump();
        expect(tester.takeException(), isA<StateError>());
      }, variant: tvos);
    }

    testWidgets('an explicit node the app has switched off',
        (WidgetTester tester) async {
      final FocusNode managed = FocusNode(debugLabel: 'play button');
      addTearDown(managed.dispose);
      await tester.pumpWidget(host(
        TvOSFollowFocusCursor(
          focusNode: managed,
          child: InkWell(
            focusNode: managed,
            onTap: () {},
            child: const Text('One'),
          ),
        ),
      ));

      // As an app does while its own dialog is up.
      managed.canRequestFocus = false;
      final List<String> printed = await printedBy(() async {
        sendFocusTo(tester, find.text('One'));
        await tester.pump();
      });
      expect(tester.takeException(), isNull);
      expect(printed, <Matcher>[contains('(play button) has canRequestFocus')]);

      managed.canRequestFocus = true;
      sendFocusTo(tester, find.text('One'));
      await tester.pump();
      expect(managed.hasPrimaryFocus, isTrue);
    }, variant: tvos);
  });

  testWidgets('on an iPhone or iPad it builds the child alone',
      (WidgetTester tester) async {
    // Same target platform as tvOS, different operating system. This is what a
    // shared build runs on a phone, where a merge would take the second control
    // away from VoiceOver.
    FlutterTvosPlatform.debugIsTvosOverride = false;
    await tester.pumpWidget(host(
      TvOSFollowFocusCursor(
        child: Row(children: <Widget>[
          ElevatedButton(onPressed: () {}, child: const Text('Play')),
          ElevatedButton(onPressed: () {}, child: const Text('Record')),
        ]),
      ),
    ));

    final SemanticsNode play = tester.getSemantics(find.text('Play'));
    final SemanticsNode record = tester.getSemantics(find.text('Record'));
    expect(play.id, isNot(record.id));
    expect(play.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(record.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(
      find.descendant(
        of: find.byType(TvOSFollowFocusCursor),
        matching: find.byType(MergeSemantics),
      ),
      findsNothing,
    );
  }, variant: tvos);

  testWidgets('off tvOS it builds the child alone, with no merge',
      (WidgetTester tester) async {
    FlutterTvosPlatform.debugIsTvosOverride = false;
    await tester.pumpWidget(host(
      TvOSFollowFocusCursor(
        child: ElevatedButton(onPressed: () {}, child: const Text('One')),
      ),
    ));

    // The framework registers the handler itself on every other platform, so
    // merging a shared Android TV build's semantics would cost it an
    // accessibility regression for nothing.
    expect(
      find.descendant(
        of: find.byType(TvOSFollowFocusCursor),
        matching: find.byType(MergeSemantics),
      ),
      findsNothing,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

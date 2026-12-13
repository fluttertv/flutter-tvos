// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/src/rcu/tv_key_filter.dart';
import 'package:flutter_tvos/src/rcu/tv_remote_controller.dart';

KeyEvent _down(LogicalKeyboardKey key) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowRight,
      logicalKey: key,
      timeStamp: Duration.zero,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusNode node;
  setUp(() {
    TvRemoteController.instance.debugReset();
    node = FocusNode();
  });
  tearDown(() {
    TvRemoteController.instance.debugReset();
    node.dispose();
  });

  group('TvKeyFilter.ignoringSwipes', () {
    test('a swiped arrow never reaches the handler', () {
      final controller = TvRemoteController.instance;
      controller.debugInit();
      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.swipe);

      final List<KeyEvent> seen = <KeyEvent>[];
      final FocusOnKeyEventCallback filtered =
          TvKeyFilter.ignoringSwipes((FocusNode n, KeyEvent e) {
        seen.add(e);
        return KeyEventResult.handled;
      });

      expect(filtered(node, _down(LogicalKeyboardKey.arrowRight)),
          KeyEventResult.ignored);
      expect(seen, isEmpty);
    });

    test('a filtered key is not consumed', () {
      // The result matters as much as the filtering. `ignored` is what lets
      // the key carry on to the rest of the chain and still move focus — the
      // swipe should move the selection, it just should not change channel.
      // Returning `handled` here would make a swipe stop moving focus at all.
      final controller = TvRemoteController.instance;
      controller.debugInit();
      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.swipe);

      final FocusOnKeyEventCallback filtered = TvKeyFilter.ignoringSwipes(
          (FocusNode n, KeyEvent e) => KeyEventResult.handled);

      expect(filtered(node, _down(LogicalKeyboardKey.arrowRight)),
          KeyEventResult.ignored);
    });

    test('a clicked arrow reaches the handler and its result stands', () {
      final controller = TvRemoteController.instance;
      controller.debugInit();
      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.click);

      final List<KeyEvent> seen = <KeyEvent>[];
      final FocusOnKeyEventCallback filtered =
          TvKeyFilter.ignoringSwipes((FocusNode n, KeyEvent e) {
        seen.add(e);
        return KeyEventResult.handled;
      });

      expect(filtered(node, _down(LogicalKeyboardKey.arrowRight)),
          KeyEventResult.handled);
      expect(seen, hasLength(1));
    });

    test('a key this plugin never announced reaches the handler', () {
      // A hardware keyboard's arrow, or any key at all before the native
      // handshake lands. Filtering these out would make an unconfigured
      // plugin look like a dead app, which is the worse failure of the two.
      final controller = TvRemoteController.instance;
      controller.debugInit();

      bool ran = false;
      final FocusOnKeyEventCallback filtered =
          TvKeyFilter.ignoringSwipes((FocusNode n, KeyEvent e) {
        ran = true;
        return KeyEventResult.handled;
      });

      expect(filtered(node, _down(LogicalKeyboardKey.arrowLeft)),
          KeyEventResult.handled);
      expect(ran, isTrue);
    });
  });

  group('TvKeyFilter.where', () {
    test('the test sees null for a key that was never announced', () {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      final List<TvKeyOrigin?> origins = <TvKeyOrigin?>[];
      final FocusOnKeyEventCallback filtered = TvKeyFilter.where(
        (TvKeyOrigin? origin, KeyEvent event) {
          origins.add(origin);
          return true;
        },
        (FocusNode n, KeyEvent e) => KeyEventResult.handled,
      );

      filtered(node, _down(LogicalKeyboardKey.keyA));
      expect(origins, <TvKeyOrigin?>[null]);
    });

    test('the test sees the actuation even when the source has no name', () {
      // An engine newer than this package. The name is unusable and the
      // finger is still a fact, so a filter written against the actuation
      // keeps working across that version gap.
      final controller = TvRemoteController.instance;
      controller.debugInit();
      controller.debugAnnounceKeySource(LogicalKeyboardKey.enter, null,
          touchInFlight: true);

      final List<TvKeyOrigin?> origins = <TvKeyOrigin?>[];
      final FocusOnKeyEventCallback filtered = TvKeyFilter.where(
        (TvKeyOrigin? origin, KeyEvent event) {
          origins.add(origin);
          return origin?.touchInFlight == false;
        },
        (FocusNode n, KeyEvent e) => KeyEventResult.handled,
      );

      expect(filtered(node, _down(LogicalKeyboardKey.enter)),
          KeyEventResult.ignored);
      expect(origins.single?.source, isNull);
      expect(origins.single?.touchInFlight, isTrue);
    });

    test('the origin is read when the key arrives, not when wrapped', () {
      // The entry is dropped on the key-up, so a wrapper that captured the
      // origin at construction would answer with whatever was held when the
      // widget was built.
      final controller = TvRemoteController.instance;
      controller.debugInit();

      final List<TvKeySource?> sources = <TvKeySource?>[];
      final FocusOnKeyEventCallback filtered = TvKeyFilter.where(
        (TvKeyOrigin? origin, KeyEvent event) {
          sources.add(origin?.source);
          return true;
        },
        (FocusNode n, KeyEvent e) => KeyEventResult.handled,
      );

      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowUp, TvKeySource.swipe);
      filtered(node, _down(LogicalKeyboardKey.arrowUp));
      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowUp, TvKeySource.click);
      filtered(node, _down(LogicalKeyboardKey.arrowUp));

      expect(sources, <TvKeySource?>[TvKeySource.swipe, TvKeySource.click]);
    });
  });
}

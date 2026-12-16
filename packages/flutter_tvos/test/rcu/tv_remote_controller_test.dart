// Copyright 2026 The FlutterTV Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/src/rcu/swipe_detector.dart';
import 'package:flutter_tvos/src/rcu/tv_remote_channels.dart';
import 'package:flutter_tvos/src/rcu/tv_direction.dart';
import 'package:flutter_tvos/src/rcu/tv_remote_controller.dart';

/// Injects a touch message onto the touches channel as if it came from native.
Future<void> _sendTouch(Map<String, dynamic> message) async {
  final codec = TvRemoteChannels.touches.codec;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    TvRemoteChannels.touches.name,
    codec.encodeMessage(message),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TvRemoteController.debugForceTvosForTesting = false;
    TvRemoteController.instance.debugReset();
  });
  tearDown(() {
    TvRemoteController.debugForceTvosForTesting = false;
    TvRemoteController.instance.debugReset();
  });

  group('TvRemoteController raw touch fan-out', () {
    test('raw listeners receive every touch event', () async {
      final events = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.0});
      await _sendTouch({'type': 'ended', 'x': 0.5, 'y': 0.0});

      expect(events.map((e) => e.phase), [
        TvRemoteTouchPhase.started,
        TvRemoteTouchPhase.move,
        TvRemoteTouchPhase.ended,
      ]);
      expect(events[1].x, closeTo(0.5, 1e-9));
    });

    test('removeRawListener stops delivery', () async {
      final events = <TvRemoteTouchEvent>[];
      void listener(TvRemoteTouchEvent e) => events.add(e);

      final controller = TvRemoteController.instance;
      controller.addRawListener(listener);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      controller.removeRawListener(listener);
      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.0});

      expect(events.length, 1);
    });

    test('drops a message whose phase or position it cannot read', () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      await _sendTouch({'type': 'garbage', 'x': 0.0, 'y': 0.0});
      // No coordinates. Defaulting them to 0.0 — which this used to do, and
      // this test used to assert — reads as a finger at the centre of the pad,
      // and SwipeDetector turns the jump there into a SwipeEvent an app acts
      // on. A position the package cannot read is one it has nothing true to
      // say about.
      await _sendTouch({'type': 'started'});
      await _sendTouch({'type': 'move', 'x': 'left a bit', 'y': 0.0});
      expect(events, isEmpty);

      // Not a blanket refusal: a well-formed message of the same phase still
      // arrives.
      await _sendTouch({'type': 'started', 'x': 0.1, 'y': 0.2});
      expect(events.single.phase, TvRemoteTouchPhase.started);
      expect(events.single.x, closeTo(0.1, 1e-9));
    });

    test('loc events reach raw listeners', () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      await _sendTouch({'type': 'loc', 'x': 0.8, 'y': 0.2});
      expect(events.single.phase, TvRemoteTouchPhase.loc);
      expect(events.single.x, closeTo(0.8, 1e-9));
    });

    test('click_s / click_e reach raw listeners as clickStart/clickEnd',
        () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      await _sendTouch({'type': 'click_s', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'click_e', 'x': 0.0, 'y': 0.0});

      expect(events.map((e) => e.phase), [
        TvRemoteTouchPhase.clickStart,
        TvRemoteTouchPhase.clickEnd,
      ]);
    });

    test('multiple raw listeners all receive events', () async {
      final listenerA = <TvRemoteTouchEvent>[];
      final listenerB = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener(listenerA.add);
      controller.addRawListener(listenerB.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      expect(listenerA.length, 1);
      expect(listenerB.length, 1);
    });

    test('unknown phase type is silently dropped', () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      await _sendTouch({'type': 'magic_phase', 'x': 0.0, 'y': 0.0});
      expect(events, isEmpty);
    });

    test('throwing listener does not block subsequent listeners', () async {
      final tailEvents = <TvRemoteTouchEvent>[];
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;

      try {
        final controller = TvRemoteController.instance;
        controller.addRawListener((e) => throw StateError('boom'));
        controller.addRawListener(tailEvents.add);
        controller.debugInit();

        await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
        expect(tailEvents.length, 1, reason: 'tail listener still runs');
        expect(errors.length, 1,
            reason: 'first listener reported via FlutterError');
      } finally {
        FlutterError.onError = previousOnError;
      }
    });

    test('cancelled phase resets internal swipe state', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.2, 'y': 0.0});
      await _sendTouch({'type': 'cancelled', 'x': 0.2, 'y': 0.0});
      // No throw — subsequent gesture starts cleanly.
      await _sendTouch({'type': 'started', 'x': 0.5, 'y': 0.5});
    });

    test('an end with no readable position still ends the gesture', () async {
      final controller = TvRemoteController.instance;
      final swipes = <SwipeEvent>[];
      controller.addSwipeListener(swipes.add);
      controller.debugInit();

      // The position guard must not reach the terminating phases. `onEnd()`
      // takes no arguments, so dropping an `ended` over an unreadable
      // coordinate protects a payload nothing reads — and leaves the detector
      // active with the previous gesture's segment start, so the next `move`
      // is measured from there and fires a swipe nobody made. The engine half
      // of this change fixed the same shape of bug in the other direction: a
      // release has to be heard whether or not the surface can be measured.
      await _sendTouch({'type': 'started', 'x': -0.9, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': -0.2, 'y': 0.0});
      await _sendTouch({'type': 'ended'});
      swipes.clear();

      await _sendTouch({'type': 'move', 'x': 0.9, 'y': 0.0});
      expect(swipes, isEmpty,
          reason: 'a move with no gesture open must not be measured against '
              'the last one');
    });

    test('init after debugReset re-attaches handlers', () async {
      final events = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      expect(events.length, 1);

      controller.debugReset();
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      expect(events.length, 1, reason: 'handler detached after reset');

      controller.addRawListener(events.add);
      controller.debugInit();
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      expect(events.length, 2, reason: 'handler reattached');
    });
  });

  group('TvRemoteConfig validation', () {
    test('rejects non-positive shortSwipeThreshold', () {
      expect(
          () => TvRemoteConfig(shortSwipeThreshold: 0), throwsAssertionError);
      expect(() => TvRemoteConfig(shortSwipeThreshold: -0.1),
          throwsAssertionError);
    });

    test('requires fastSwipeThreshold >= shortSwipeThreshold', () {
      expect(
          () =>
              TvRemoteConfig(shortSwipeThreshold: 0.5, fastSwipeThreshold: 0.3),
          throwsAssertionError);
    });

    test('rejects non-positive dpadDeadZone', () {
      expect(() => TvRemoteConfig(dpadDeadZone: 0), throwsAssertionError);
      expect(() => TvRemoteConfig(dpadDeadZone: -1), throwsAssertionError);
    });

    test('rejects non-positive continuousSwipeMoveThreshold', () {
      expect(() => TvRemoteConfig(continuousSwipeMoveThreshold: 0),
          throwsAssertionError);
    });

    test('accepts sentinel dpadDeadZone > 1.0 to disable bias', () {
      expect(() => const TvRemoteConfig(dpadDeadZone: 2.0), returnsNormally);
    });

    test('toMap serializes every field', () {
      const cfg = TvRemoteConfig(
        shortSwipeThreshold: 0.4,
        fastSwipeThreshold: 0.6,
        dpadDeadZone: 0.7,
        continuousSwipeMoveThreshold: 5,
        keyRepeatInitialDelay: Duration(milliseconds: 500),
        keyRepeatInterval: Duration(milliseconds: 100),
      );
      expect(cfg.toMap(), {
        'shortSwipeThreshold': 0.4,
        'fastSwipeThreshold': 0.6,
        'dpadDeadZone': 0.7,
        'continuousSwipeMoveThreshold': 5,
        'keyRepeatInitialDelayMs': 500,
        'keyRepeatIntervalMs': 100,
      });
    });
  });

  group('TvRemoteController config dispatch', () {
    // Intercept the button method channel to record `configure` calls
    // sent from Dart to native.
    final configureCalls = <Map<String, Object?>>[];

    setUp(() {
      configureCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        if (call.method == 'configure') {
          configureCalls.add(Map<String, Object?>.from(call.arguments as Map));
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button, null);
    });

    test('init pushes the current config to native', () async {
      TvRemoteController.instance.config = const TvRemoteConfig(
        shortSwipeThreshold: 0.4,
      );
      TvRemoteController.instance.debugInit();
      // Method call is async; let the event loop drain.
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls.length, greaterThanOrEqualTo(1));
      final last = configureCalls.last;
      expect(last['shortSwipeThreshold'], 0.4);
      expect(last['dpadDeadZone'], 0.5); // default preserved
    });

    test('config reassignment pushes updated values', () async {
      TvRemoteController.instance.debugInit();
      await Future<void>.delayed(Duration.zero);
      final baseline = configureCalls.length;

      TvRemoteController.instance.config =
          const TvRemoteConfig(dpadDeadZone: 0.8);
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls.length, greaterThan(baseline));
      expect(configureCalls.last['dpadDeadZone'], 0.8);
    });

    test('configure handshake retries until the native handler is ready', () {
      // Virtual time (fakeAsync) so the 100 ms retry ticks are driven
      // deterministically — no dependency on a real-wall-clock window landing
      // a retry, which a starved CI runner could blow.
      fakeAsync((async) {
        // Simulate the AOT/release startup race deterministically: while
        // `nativeReady` is false the handler throws MissingPluginException,
        // exactly as the unregistered native side does. (Setting the mock
        // handler to null instead would fall through to the real platform
        // dispatcher, whose reply fakeAsync can't pump — the call would hang.)
        bool nativeReady = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          if (!nativeReady) {
            throw MissingPluginException(
                'FlutterTvRemotePlugin not registered');
          }
          if (call.method == 'configure') {
            configureCalls
                .add(Map<String, Object?>.from(call.arguments as Map));
          }
          return null;
        });

        TvRemoteController.instance.debugInit(); // fires the retry loop

        // Several 100 ms retry ticks pass with native unregistered — every
        // attempt throws MissingPluginException and is retried; nothing lands.
        async.elapse(const Duration(milliseconds: 500));
        expect(configureCalls, isEmpty,
            reason: 'no configure should land while native is unregistered');

        // Native comes online — the next retry tick succeeds.
        nativeReady = true;
        async.elapse(const Duration(milliseconds: 100));
        expect(configureCalls, isNotEmpty,
            reason: 'retry should deliver configure once native registers');
      });
    });

    test('exhausting the retry budget reports instead of failing silently', () {
      fakeAsync((async) {
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        // Native never registers — every one of the 50 attempts throws.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          throw MissingPluginException('never registers');
        });

        TvRemoteController.instance.debugInit();
        // 50 attempts × 100 ms = 5 s; elapse well past the budget.
        async.elapse(const Duration(seconds: 7));

        expect(configureCalls, isEmpty);
        expect(errors, isNotEmpty,
            reason:
                'budget exhaustion must surface via FlutterError.reportError');
        expect(errors.single.library, 'flutter_tvos');
        expect(errors.single.exception, isA<MissingPluginException>());
        expect(errors.single.context.toString(), contains('acknowledged none'),
            reason: 'the dead input path is the consequence worth naming, not '
                'the tuning that did not land');
      });
    });

    test('a push superseded before any was acknowledged still reports', () {
      fakeAsync((async) {
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          throw MissingPluginException('never registers');
        });

        TvRemoteController.instance.debugInit();
        // Supersession itself reports nothing: the loop bailing out cannot
        // know whether the newer push is about to land, and reporting here
        // fired on an ordinary cold start. What must still hold is that
        // chained supersessions cannot postpone the report forever — each
        // fresh push starts a fresh *loop*, but the failed attempts are
        // counted across all of them, so the budget is reached anyway.
        async.elapse(const Duration(milliseconds: 250));
        expect(errors, isEmpty, reason: 'nothing has given up yet');

        TvRemoteController.instance.config =
            const TvRemoteConfig(dpadDeadZone: 0.5);
        async.elapse(const Duration(milliseconds: 150));
        expect(errors, isEmpty,
            reason: 'the superseded loop stays quiet; the new one is trying');

        // 50 attempts 100 ms apart, minus what the first push already spent.
        async.elapse(const Duration(seconds: 6));

        expect(errors, hasLength(1));
        expect(errors.single.library, 'flutter_tvos');
        expect(errors.single.context.toString(), contains('across every push'));
        expect(errors.single.context.toString(), contains('acknowledged none'));
      });
    });

    test('the ordinary cold-start race reports nothing', () {
      fakeAsync((async) {
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        // `init()` and a `config` assignment in the same turn is two pushes,
        // and the first `configure` throwing MissingPluginException is the
        // documented normal path. Reporting at supersession time turned that
        // sequence into a fabricated "the touchpad is dead, no touch events
        // reach Dart" sent to FlutterError.onError — i.e. to the app's crash
        // reporter — at every launch, 100 ms before the handshake landed. It
        // also latched, so the genuinely dead handshake could never report.
        bool registered = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          if (!registered) {
            throw MissingPluginException('not yet');
          }
          return null;
        });

        TvRemoteController.instance.debugInit();
        TvRemoteController.instance.config =
            const TvRemoteConfig(dpadDeadZone: 0.5);
        async.elapse(const Duration(milliseconds: 50));
        registered = true;
        async.elapse(const Duration(seconds: 10));

        expect(errors, isEmpty);
      });
    });

    test('a failure after a handshake landed is reported as the lesser thing',
        () {
      fakeAsync((async) {
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        bool nativeReady = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          if (!nativeReady) {
            throw MissingPluginException('went away');
          }
          return null;
        });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 100));
        expect(errors, isEmpty);

        // The channel is open — the gate native keeps behind `configure` was
        // opened by that first call and stays open. A later push failing is a
        // real failure, and must still be reported, but calling the touchpad
        // dead would be false.
        nativeReady = false;
        TvRemoteController.instance.config =
            const TvRemoteConfig(dpadDeadZone: 0.5);
        async.elapse(const Duration(seconds: 7));

        expect(errors, hasLength(1));
        expect(errors.single.context.toString(), contains('is live'));
        expect(errors.single.context.toString(),
            isNot(contains('acknowledged none')));
      });
    });

    // The count outlives a push on purpose, so a chain of supersessions cannot
    // postpone the report forever. It must not outlive the *report*: the budget
    // check sits before the `configure` call, so a spent budget meant every
    // later push returned without attempting one, and provenance stayed dead
    // for the life of the process even once native was there to answer. The app
    // that meets this is the ordinary one -- launch while the plugin is not
    // registered, then reassign `config` on the screen that finally needs the
    // distinction.
    test('a push after the budget drained is still attempted', () {
      fakeAsync((async) {
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = previousOnError);

        bool registered = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          if (!registered) {
            throw MissingPluginException('not registered yet');
          }
          if (call.method == 'configure') {
            configureCalls
                .add(Map<String, Object?>.from(call.arguments as Map));
            return <String, Object?>{
              'protocol': 1,
              'features': <String>['keySources'],
            };
          }
          return null;
        });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(seconds: 7));
        expect(errors, hasLength(1),
            reason: 'the budget has to have drained, or this proves nothing');
        expect(configureCalls, isEmpty);

        // Native arrives late: a view controller attaching, a hot restart,
        // anything that was not ready at launch.
        registered = true;
        TvRemoteController.instance.config =
            const TvRemoteConfig(dpadDeadZone: 0.8);
        async.elapse(const Duration(milliseconds: 200));

        expect(configureCalls, hasLength(1),
            reason: 'the new push must reach native rather than return on a '
                'budget the previous push already spent');
        expect(configureCalls.single['dpadDeadZone'], 0.8);
        expect(TvRemoteController.instance.announcesKeySources, isTrue,
            reason: 'and the handshake it carried has to count');
        expect(errors, hasLength(1),
            reason: 'the report stays once per controller');
      });
    });
  });

  group('TvRemoteController platform guard', () {
    // Both cases call the real `init`, which records that this is not tvOS.
    // The file-level tearDown clears it; noted because the flag is what the
    // capability getters read, so a file without that tearDown would carry it
    // into every later group.
    test('init is a no-op when not running on tvOS', () async {
      final configureCalls = <Map<String, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        if (call.method == 'configure') {
          configureCalls.add(Map<String, Object?>.from(call.arguments as Map));
        }
        return null;
      });

      try {
        TvRemoteController.instance.init();
        await Future<void>.delayed(Duration.zero);

        expect(configureCalls, isEmpty);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button, null);
      }
    });

    test('and the capability getters answer false rather than wait forever', () {
      // Off tvOS the handshake is neither pending nor given up on, and will
      // never land: there is no plugin to answer it. Reported as null -- "ask
      // again later" -- a shared codebase that waits for an answer before
      // deciding waits for the life of the process.
      expect(TvRemoteController.instance.announcesKeySources, isNull,
          reason: 'precondition: nothing has asked yet');

      TvRemoteController.instance.init();

      expect(TvRemoteController.instance.announcesKeySources, isFalse);
      expect(TvRemoteController.instance.announcesKeyActuation, isFalse);
      expect(TvRemoteController.instance.announcesReleaseReason, isFalse);
      expect(TvRemoteController.instance.capabilities, isNull,
          reason: 'there is no engine to have stated any');
    });
  });

  group('TvRemoteController initialization regression tests', () {
    final configureCalls = <Map<String, Object?>>[];

    setUp(() {
      TvRemoteController.debugForceTvosForTesting = true;
      configureCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        if (call.method == 'configure') {
          configureCalls.add(Map<String, Object?>.from(call.arguments as Map));
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button, null);
    });

    test('adding a raw listener does not implicitly initialize', () async {
      final events = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;

      controller.addRawListener(events.add);
      await Future<void>.delayed(Duration.zero);
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});

      expect(configureCalls, isEmpty,
          reason: 'listener registration should not attach native channels');
      expect(events, isEmpty,
          reason: 'touch events should wait for explicit init()');

      controller.init();
      await Future<void>.delayed(Duration.zero);
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});

      expect(configureCalls.length, 1);
      expect(events.length, 1);
    });

    test('init is binding-safe for app entrypoints', () async {
      TvRemoteController.instance.init();
      await Future<void>.delayed(Duration.zero);

      expect(WidgetsBinding.instance, isNotNull);
      expect(configureCalls.length, 1);
    });

    test('first input before explicit init is not handled implicitly',
        () async {
      final events = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls, isEmpty,
          reason: 'native input should not implicitly initialize Dart state');

      controller.init();
      controller.addRawListener(events.add);
      await Future<void>.delayed(Duration.zero);

      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.0});

      expect(configureCalls.length, 1);
      expect(events.length, 1,
          reason:
              'events should resume after explicit init and listener setup');
    });

    test('adding a swipe listener does not implicitly initialize', () async {
      final swipes = <SwipeEvent>[];
      final controller = TvRemoteController.instance;

      controller.addSwipeListener(swipes.add);
      await Future<void>.delayed(Duration.zero);
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(configureCalls, isEmpty,
          reason: 'listener registration should not attach native channels');
      expect(swipes, isEmpty,
          reason: 'swipe events should wait for explicit init()');

      controller.init();
      await Future<void>.delayed(Duration.zero);
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(configureCalls.length, 1);
      expect(swipes.length, 1);
    });

    test('config before init is pushed once on explicit init', () async {
      final controller = TvRemoteController.instance;

      controller.config = const TvRemoteConfig(dpadDeadZone: 0.9);
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls, isEmpty,
          reason: 'config assignment should not initialize native channels');

      controller.init();
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls.length, 1,
          reason: 'initial config should be sent exactly once');
      expect(configureCalls.single['dpadDeadZone'], 0.9);
    });

    test('hot restart requires explicit re-init before events resume',
        () async {
      final controller = TvRemoteController.instance;
      final beforeRestart = <TvRemoteTouchEvent>[];
      final afterRestart = <TvRemoteTouchEvent>[];

      controller.init();
      controller.addRawListener(beforeRestart.add);
      await Future<void>.delayed(Duration.zero);

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      expect(beforeRestart.length, 1);

      controller.debugReset();
      TvRemoteController.debugForceTvosForTesting = true;
      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.0});

      expect(beforeRestart.length, 1,
          reason: 'events should stop after hot restart drops handlers');

      controller.init();
      controller.addRawListener(afterRestart.add);
      await Future<void>.delayed(Duration.zero);

      await _sendTouch({'type': 'ended', 'x': 0.5, 'y': 0.0});

      expect(afterRestart.length, 1,
          reason: 'main() must re-init so new listeners receive events');
    });
  });

  group('Edge cases', () {
    final configureCalls = <Map<String, Object?>>[];

    setUp(() {
      configureCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        if (call.method == 'configure') {
          configureCalls.add(Map<String, Object?>.from(call.arguments as Map));
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button, null);
    });

    test('init() second call does not re-push config', () async {
      TvRemoteController.instance.debugInit();
      await Future<void>.delayed(Duration.zero);
      final firstCount = configureCalls.length;

      TvRemoteController.instance.debugInit();
      await Future<void>.delayed(Duration.zero);

      expect(configureCalls.length, firstCount,
          reason: 'second init() should be a no-op');
    });

    test('config setter before init() is pushed on init()', () async {
      TvRemoteController.instance.config = const TvRemoteConfig(
        dpadDeadZone: 0.9,
      );
      // Pre-init mutations don't ship to native (no handler attached
      // yet). The dispatch must happen on first init().
      await Future<void>.delayed(Duration.zero);
      expect(configureCalls, isEmpty,
          reason: 'pre-init config setter must not push prematurely');

      TvRemoteController.instance.debugInit();
      await Future<void>.delayed(Duration.zero);
      expect(configureCalls.last['dpadDeadZone'], 0.9);
    });

    test('addRawListener during dispatch fires only on next event', () async {
      final orderLog = <String>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener((_) {
        orderLog.add('outer');
        // Adding mid-dispatch must not surface for the current event —
        // List.of(...) snapshot is taken before iteration.
        controller.addRawListener((_) => orderLog.add('inner'));
      });
      controller.debugInit();

      final codec = TvRemoteChannels.touches.codec;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'started', 'x': 0.0, 'y': 0.0}),
        (_) {},
      );

      expect(orderLog, ['outer'],
          reason: 'newly added listener must not fire for the same event');

      // Second event — both listeners now installed.
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'move', 'x': 0.5, 'y': 0.0}),
        (_) {},
      );
      expect(orderLog, ['outer', 'outer', 'inner']);
    });

    test('removeRawListener during dispatch — current iteration still fires',
        () async {
      final received = <String>[];
      final controller = TvRemoteController.instance;
      void secondListener(TvRemoteTouchEvent e) {
        received.add('second');
      }

      void firstListener(TvRemoteTouchEvent e) {
        received.add('first');
        // Remove the second listener during dispatch — but it should
        // still fire on this event (snapshot semantics).
        controller.removeRawListener(secondListener);
      }

      controller.addRawListener(firstListener);
      controller.addRawListener(secondListener);
      controller.debugInit();

      final codec = TvRemoteChannels.touches.codec;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'started', 'x': 0.0, 'y': 0.0}),
        (_) {},
      );

      expect(received, ['first', 'second']);

      // Second event: secondListener was removed, only first should run.
      received.clear();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'move', 'x': 0.5, 'y': 0.0}),
        (_) {},
      );
      expect(received, ['first']);
    });

    test('x/y outside [-1, 1] are passed through unclamped', () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      final codec = TvRemoteChannels.touches.codec;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'move', 'x': 1.5, 'y': -2.0}),
        (_) {},
      );

      expect(events.single.x, closeTo(1.5, 1e-9));
      expect(events.single.y, closeTo(-2.0, 1e-9));
    });

    test('phase string with wrong case is silently dropped', () async {
      final events = <TvRemoteTouchEvent>[];
      TvRemoteController.instance.addRawListener(events.add);
      TvRemoteController.instance.debugInit();

      final codec = TvRemoteChannels.touches.codec;
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'STARTED', 'x': 0.0, 'y': 0.0}),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        TvRemoteChannels.touches.name,
        codec.encodeMessage({'type': 'Started', 'x': 0.0, 'y': 0.0}),
        (_) {},
      );

      expect(events, isEmpty,
          reason: 'phase strings are case-sensitive on the wire');
    });

    test('TvRemoteConfig accepts Duration.zero for repeat parameters', () {
      expect(
        () => const TvRemoteConfig(
          keyRepeatInitialDelay: Duration.zero,
          keyRepeatInterval: Duration.zero,
        ),
        returnsNormally,
      );
    });

    test('TvRemoteConfig.toMap uses exact wire-format keys', () {
      // Drift detection: native plugin reads these exact keys from the
      // configure args dict. If you rename one, the engine side must
      // mirror — this test will alarm on drift.
      const cfg = TvRemoteConfig(
        shortSwipeThreshold: 0.1,
        fastSwipeThreshold: 0.2,
        dpadDeadZone: 0.3,
        continuousSwipeMoveThreshold: 4,
        keyRepeatInitialDelay: Duration(milliseconds: 100),
        keyRepeatInterval: Duration(milliseconds: 50),
      );
      final map = cfg.toMap();
      expect(
          map.keys,
          containsAll(<String>[
            'shortSwipeThreshold',
            'fastSwipeThreshold',
            'dpadDeadZone',
            'continuousSwipeMoveThreshold',
            'keyRepeatInitialDelayMs',
            'keyRepeatIntervalMs',
          ]));
      expect(map['keyRepeatInitialDelayMs'], 100);
      expect(map['keyRepeatIntervalMs'], 50);
    });
  });

  group('TvRemoteController swipe listener fan-out', () {
    test('emits SwipeEvent on threshold-crossing move', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(events.length, 1);
      expect(events.single.direction, TvDirection.right);
      expect(events.single.magnitude, closeTo(0.4, 1e-9));
      expect(events.single.isFast, isFalse);
    });

    test('emits isFast=true when fastThreshold is crossed', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.6, 'y': 0.0});

      expect(events.single.isFast, isTrue);
    });

    test('no event under shortThreshold', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.1, 'y': 0.0});

      expect(events, isEmpty);
    });

    test('multi-segment swipe — 3 emits in one touch', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.8, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 1.2, 'y': 0.0});

      expect(events.length, 3);
      expect(events.every((e) => e.direction == TvDirection.right), isTrue);
    });

    test('direction switch mid-touch', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.0}); // right
      // After right emit, segment resets to (0.5, 0). Move to (0.5, 0.5):
      // dy=0.5 > shortThreshold → Down event.
      await _sendTouch({'type': 'move', 'x': 0.5, 'y': 0.5});

      expect(events.length, 2);
      expect(events[0].direction, TvDirection.right);
      expect(events[1].direction, TvDirection.down);
    });

    test('multiple listeners all receive same event', () async {
      final listenerA = <SwipeEvent>[];
      final listenerB = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(listenerA.add);
      controller.addSwipeListener(listenerB.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(listenerA.length, 1);
      expect(listenerB.length, 1);
    });

    test('removeSwipeListener stops delivery', () async {
      final events = <SwipeEvent>[];
      void listener(SwipeEvent e) => events.add(e);

      final controller = TvRemoteController.instance;
      controller.addSwipeListener(listener);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});
      controller.removeSwipeListener(listener);
      await _sendTouch({'type': 'move', 'x': 0.8, 'y': 0.0});

      expect(events.length, 1);
    });

    test('throwing swipe listener does not block subsequent listeners',
        () async {
      final tailEvents = <SwipeEvent>[];
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;

      try {
        final controller = TvRemoteController.instance;
        controller.addSwipeListener((e) => throw StateError('boom'));
        controller.addSwipeListener(tailEvents.add);
        controller.debugInit();

        await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
        await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

        expect(tailEvents.length, 1, reason: 'tail listener still runs');
        expect(errors.length, 1,
            reason: 'first listener reported via FlutterError');
      } finally {
        FlutterError.onError = previousOnError;
      }
    });

    test('addSwipeListener during dispatch fires only on next event', () async {
      final orderLog = <String>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener((_) {
        orderLog.add('outer');
        controller.addSwipeListener((_) => orderLog.add('inner'));
      });
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(orderLog, ['outer'],
          reason: 'newly added listener must not fire for the same event');

      // Second swipe — both listeners now installed.
      await _sendTouch({'type': 'move', 'x': 0.8, 'y': 0.0});
      expect(orderLog, ['outer', 'outer', 'inner']);
    });

    test('removeSwipeListener during dispatch — current iteration still fires',
        () async {
      final received = <String>[];
      final controller = TvRemoteController.instance;
      void secondListener(SwipeEvent e) => received.add('second');
      void firstListener(SwipeEvent e) {
        received.add('first');
        controller.removeSwipeListener(secondListener);
      }

      controller.addSwipeListener(firstListener);
      controller.addSwipeListener(secondListener);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(received, ['first', 'second']);

      received.clear();
      await _sendTouch({'type': 'move', 'x': 0.8, 'y': 0.0});
      expect(received, ['first']);
    });

    test('debugReset clears swipe listeners', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      controller.debugReset();
      // Re-init (without re-registering listener).
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(events, isEmpty, reason: 'debugReset() must drop swipe listeners');
    });

    test(
        'config change rebuilds detector — new thresholds in effect on '
        'next move', () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      // Default shortSwipeThreshold is 0.3 — a 0.15 move would not emit.
      // Lower the threshold to 0.1 and confirm the next move now emits.
      controller.config = const TvRemoteConfig(
        shortSwipeThreshold: 0.1,
      );

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.15, 'y': 0.0});

      expect(events.length, 1,
          reason: 'detector should rebuild with the new threshold');
    });

    test('cancelled phase resets swipe state — next gesture starts fresh',
        () async {
      final events = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addSwipeListener(events.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});
      expect(events.length, 1);

      // Cancel mid-gesture. Next started/move stream should behave as
      // fresh — no leftover segment state.
      await _sendTouch({'type': 'cancelled', 'x': 0.4, 'y': 0.0});
      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      expect(events.length, 2,
          reason: 'second gesture should emit a new event after cancel');
    });

    test('parallel raw + swipe listeners both fire on the same gesture',
        () async {
      final raws = <TvRemoteTouchEvent>[];
      final swipes = <SwipeEvent>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener(raws.add);
      controller.addSwipeListener(swipes.add);
      controller.debugInit();

      await _sendTouch({'type': 'started', 'x': 0.0, 'y': 0.0});
      await _sendTouch({'type': 'move', 'x': 0.4, 'y': 0.0});

      // Raw gets all phases (started + move), swipe only the threshold-
      // crossing move.
      expect(raws.length, 2);
      expect(swipes.length, 1);
    });
  });

  group('TvRemoteController key provenance', () {
    /// Announce a key-down the way native does: the provenance message first,
    /// which is the whole point — after the key event it would be too late,
    /// `Focus.onKeyEvent` having already run.
    Future<void> keyDown(LogicalKeyboardKey key, String source) => _sendTouch({
          'type': 'key',
          'logical': key.keyId,
          'down': true,
          'source': source,
        });

    Future<void> keyUp(LogicalKeyboardKey key) => _sendTouch({
          'type': 'key',
          'logical': key.keyId,
          'down': false,
        });

    test(
        'a clicked arrow and a swiped arrow are the same key, told apart by '
        'source', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowRight, 'click');
      expect(controller.sourceOf(LogicalKeyboardKey.arrowRight),
          TvKeySource.click);

      await keyUp(LogicalKeyboardKey.arrowRight);
      await keyDown(LogicalKeyboardKey.arrowRight, 'swipe');
      expect(controller.sourceOf(LogicalKeyboardKey.arrowRight),
          TvKeySource.swipe);
    });

    test('every source arrives', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      for (final (String wire, TvKeySource source) in <(String, TvKeySource)>[
        ('swipe', TvKeySource.swipe),
        ('click', TvKeySource.click),
        ('press', TvKeySource.press),
        ('media', TvKeySource.media),
      ]) {
        await keyDown(LogicalKeyboardKey.select, wire);
        expect(controller.sourceOf(LogicalKeyboardKey.select), source,
            reason: 'wire value "$wire"');
        await keyUp(LogicalKeyboardKey.select);
      }
    });

    test('the answer stands while the key is held and goes on the up',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // Native sends nothing on a repeat, so a KeyRepeatEvent has to be
      // answered from the entry the original down left behind.
      await keyDown(LogicalKeyboardKey.arrowUp, 'swipe');
      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.swipe);
      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.swipe,
          reason: 'reading it must not consume it: two listeners may ask');

      await keyUp(LogicalKeyboardKey.arrowUp);
      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull);
    });

    test('a key this plugin never announced is not attributed', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // An external keyboard's arrow does not pass through the remote plugin,
      // so nothing precedes it. Answering with a stale source would be worse
      // than answering nothing.
      await keyDown(LogicalKeyboardKey.arrowLeft, 'swipe');
      await keyUp(LogicalKeyboardKey.arrowLeft);

      expect(controller.sourceOf(LogicalKeyboardKey.arrowLeft), isNull);
      expect(controller.sourceOf(LogicalKeyboardKey.keyA), isNull);
    });

    test('an unrecognised source answers null, not the previous hold',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowDown, 'click');
      // A newer engine naming a source this version of the package does not
      // know: the honest answer is "cannot say".
      await keyDown(LogicalKeyboardKey.arrowDown, 'dictation');

      expect(controller.sourceOf(LogicalKeyboardKey.arrowDown), isNull);
    });

    test('a malformed provenance message changes nothing', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'press');
      await _sendTouch({'type': 'key', 'down': true, 'source': 'swipe'});

      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.press);
    });

    test('provenance does not reach raw touch listeners', () async {
      final events = <TvRemoteTouchEvent>[];
      final controller = TvRemoteController.instance;
      controller.addRawListener(events.add);
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'swipe');

      // It is not a touch and has no coordinates; delivering it as one would
      // put a phantom event at (0, 0) through every consumer.
      expect(events, isEmpty);
    });

    test('the test seam and the channel record the same thing', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'click');
      final TvKeySource? throughTheChannel =
          controller.sourceOf(LogicalKeyboardKey.arrowUp);
      controller.debugReset();
      controller.debugInit();

      // An app's own tests drive the seam instead of crafting a channel
      // message, so the two must not drift apart: what the seam records has to
      // be what a real announcement would have left behind, and passing null
      // has to mean the up.
      controller.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowUp, TvKeySource.click);
      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), throughTheChannel);
      expect(throughTheChannel, isNotNull,
          reason: 'guard against null == null');

      // Forgetting is its own method now. A null source states an origin whose
      // source this package cannot name — which still has an actuation to
      // report — and that is not the same state as a released key.
      controller.debugForgetKeySource(LogicalKeyboardKey.arrowUp);
      expect(controller.originOf(LogicalKeyboardKey.arrowUp), isNull);
      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull);

      controller.debugAnnounceKeySource(LogicalKeyboardKey.arrowUp, null,
          touchInFlight: true);
      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull);
      expect(
          controller.originOf(LogicalKeyboardKey.arrowUp)?.touchInFlight, isTrue,
          reason: 'a nameless source is not a missing origin');
    });

    test('a source decoded at runtime is the value an app wrote down',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'swipe');
      final TvKeySource? decoded =
          controller.sourceOf(LogicalKeyboardKey.arrowUp);

      // The trap this guards. TvKeySource is a class now, so equality is
      // something the class has to get right rather than something the
      // language hands over. Dart canonicalises const instances, so a test
      // written with a const value on BOTH sides of the comparison passes
      // whatever `==` does — the decode has to be on one side of it, as it is
      // here, for the comparison to mean anything.
      expect(decoded, TvKeySource.swipe);
      expect(decoded == TvKeySource.swipe, isTrue);
      expect(decoded?.hashCode, TvKeySource.swipe.hashCode,
          reason: 'equal values must hash alike or a Set/Map of them breaks');
      expect(identical(decoded, TvKeySource.swipe), isTrue,
          reason: 'the decode should hand back the canonical instance');
      expect(decoded.toString(), 'TvKeySource.swipe');
    });

    test('values is exactly what the wire decode knows', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // Round-trips every public value through its own name. values and the
      // decoder are two lists of the same four strings, and this is what stops
      // them drifting: adding a source to one without the other fails here.
      for (final TvKeySource source in TvKeySource.values) {
        await keyDown(LogicalKeyboardKey.select, source.name);
        expect(controller.sourceOf(LogicalKeyboardKey.select), source,
            reason: 'wire name "${source.name}"');
        await keyUp(LogicalKeyboardKey.select);
      }
    });

    test('a logical id that arrives as a whole double is still recorded',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // JSONMessageCodec is free to hand back 4294968068.0 for a whole
      // number, and does on some runtimes. Reading only `int` dropped every
      // announcement there, which disabled swipe-vs-click filtering wholesale
      // while every test passed.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowUp.keyId.toDouble(),
        'down': true,
        'source': 'swipe',
      });

      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.swipe);
    });

    test('a logical id with a fraction is not recorded', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'press');
      // Not a key id at all. Truncating it would attribute the source to
      // whichever key the truncation happens to land on.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowUp.keyId + 0.5,
        'down': true,
        'source': 'swipe',
      });

      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.press);
    });

    test('a source of the wrong type leaves a good entry alone', () async {
      final controller = TvRemoteController.instance;
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'swipe');

      // Malformed is not the same as unknown, and the two must not share a
      // path. An unknown *name* has to overwrite — that is a newer engine
      // naming a source this version cannot read, and the stale one would be
      // wrong. A value that is not a string at all is the wire disagreeing,
      // and acting on it would replace a source the app can read with one it
      // cannot.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowUp.keyId,
        'down': true,
        'source': <String>[],
      });
      expect(
          controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.swipe);
      expect(errors, hasLength(1));
      expect(errors.single.exception.toString(), contains('`source`'));

      // The unknown-name half, for contrast: it does overwrite.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowUp.keyId,
        'down': true,
        'source': 'dictation',
      });
      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull);
    });

    test('a down field that is neither true nor false releases the key',
        () async {
      final controller = TvRemoteController.instance;
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);
      controller.debugInit();

      // Deliberately the less conservative of the two directions, because the
      // costs are not symmetric. Keeping the entry — "a malformed message
      // changes nothing", which this asserted for one commit — leaves a
      // released key reading `click` for the life of the process, and
      // TvKeyFilter then answers from it on every later press of that key. A
      // dropped entry costs one "cannot say".
      for (final Object? malformed in <Object?>[null, 0, 'false']) {
        await keyDown(LogicalKeyboardKey.arrowUp, 'click');
        expect(
            controller.sourceOf(LogicalKeyboardKey.arrowUp), TvKeySource.click);

        await _sendTouch({
          'type': 'key',
          'logical': LogicalKeyboardKey.arrowUp.keyId,
          'down': malformed,
        });
        expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull,
            reason: 'down: $malformed');
      }

      // And it is reported, once, because a stream of these is the feature
      // silently off rather than one odd message.
      expect(errors, hasLength(1));
      expect(errors.single.exception.toString(), contains('`down`'));

      // An honest false still releases it.
      await keyUp(LogicalKeyboardKey.arrowUp);
      expect(controller.originOf(LogicalKeyboardKey.arrowUp), isNull);
    });

    test('actuation tells a clicked surface from a controller button',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // Both arrive as UIPressTypeSelect natively and so as the same key with
      // the same source. The finger is the only difference there is.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.select.keyId,
        'down': true,
        'source': 'click',
        'actuation': 'touch',
      });
      expect(controller.originOf(LogicalKeyboardKey.select),
          const TvKeyOrigin(sourceName: 'click', touchInFlight: true));

      await keyUp(LogicalKeyboardKey.select);
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.select.keyId,
        'down': true,
        'source': 'click',
        'actuation': 'mechanical',
      });
      expect(controller.originOf(LogicalKeyboardKey.select),
          const TvKeyOrigin(sourceName: 'click', touchInFlight: false));
      expect(controller.sourceOf(LogicalKeyboardKey.select), TvKeySource.click,
          reason: 'the source is the same for both: that is the point');
    });

    test('an actuation this version cannot read answers cannot-say', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      // Absent, and present but unknown. Neither may be forced into one of
      // the two buckets it is not: a third value from a newer engine must not
      // read as "no finger".
      for (final Object? wire in <Object?>[null, 'stylus', 7]) {
        await _sendTouch({
          'type': 'key',
          'logical': LogicalKeyboardKey.arrowUp.keyId,
          'down': true,
          'source': 'press',
          'actuation': wire,
        });
        expect(controller.originOf(LogicalKeyboardKey.arrowUp)?.touchInFlight,
            isNull,
            reason: 'actuation: $wire');
        await keyUp(LogicalKeyboardKey.arrowUp);
      }
    });

    test('an unknown source still answers whether a finger was involved',
        () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowDown, 'click');
      // An engine newer than this package, naming something it has never
      // heard of. The name is unusable, so sourceOf says so — but the
      // actuation is a measurement, not a name, and it still classifies.
      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowDown.keyId,
        'down': true,
        'source': 'dictation',
        'actuation': 'mechanical',
      });

      expect(controller.sourceOf(LogicalKeyboardKey.arrowDown), isNull,
          reason: 'naming it a source this version knows would be a lie');
      expect(controller.originOf(LogicalKeyboardKey.arrowDown),
          const TvKeyOrigin(sourceName: 'dictation', touchInFlight: false),
          reason: 'and the stale click must not survive underneath it');
      expect(
          controller.originOf(LogicalKeyboardKey.arrowDown)?.sourceName,
          'dictation',
          reason: 'an app that cannot act on it can still report what it was');
    });

    test('debugReset forgets what was held', () async {
      final controller = TvRemoteController.instance;
      controller.debugInit();

      await keyDown(LogicalKeyboardKey.arrowUp, 'swipe');
      controller.debugReset();

      expect(controller.sourceOf(LogicalKeyboardKey.arrowUp), isNull);
    });
  });

  group('TvRemoteController engine capabilities', () {
    // Three states, and the whole point is that they are three. Collapsing
    // "not answered yet" into "announces nothing" makes every app wait
    // forever on an old engine; collapsing it the other way makes an app
    // trust a provenance answer it never received.

    void mockConfigureReply(Object? Function() reply) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        return call.method == 'configure' ? reply() : null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button, null);
      });
    }

    test('nothing is known before the handshake lands', () {
      fakeAsync((async) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          throw MissingPluginException('not registered yet');
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(TvRemoteChannels.button, null);
        });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        expect(TvRemoteController.instance.capabilities, isNull);
        expect(TvRemoteController.instance.announcesKeySources, isNull,
            reason: 'null means "cannot say yet", not "announces nothing"');
      });
    });

    // The fourth state the three-state doc did not cover: the handshake will
    // never land. `null` says "cannot say yet", and said it for the life of the
    // process, so an app that waits for the answer waits forever and a screen
    // that needs the distinction never falls back. Once the budget has drained
    // nothing is coming, which is exactly what `false` already promises its
    // reader.
    test('giving up on the handshake is an answer, not a silence', () {
      fakeAsync((async) {
        final previousOnError = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {};
        addTearDown(() => FlutterError.onError = previousOnError);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button,
                (MethodCall call) async {
          throw MissingPluginException('never registers');
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(TvRemoteChannels.button, null);
        });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));
        expect(TvRemoteController.instance.announcesKeySources, isNull,
            reason: 'still retrying, so still unknown');

        async.elapse(const Duration(seconds: 7));

        expect(TvRemoteController.instance.announcesKeySources, isFalse);
        expect(TvRemoteController.instance.announcesKeyActuation, isFalse);
        expect(TvRemoteController.instance.announcesReleaseReason, isFalse);
        expect(TvRemoteController.instance.capabilities, isNull,
            reason: 'nothing was ever received to read capabilities off');
      });
    });

    test('an engine that replies nothing is known to announce nothing', () {
      fakeAsync((async) {
        // What every engine built before the capability reply does.
        mockConfigureReply(() => null);

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        expect(TvRemoteController.instance.capabilities, isNull);
        expect(TvRemoteController.instance.announcesKeySources, isFalse,
            reason: 'the handshake landed, so the silence is an answer');
      });
    });

    test('a reply names what the engine can do', () {
      fakeAsync((async) {
        mockConfigureReply(() => <String, Object?>{
              'protocol': 1,
              'features': <String>[
                'keySources',
                'keyActuation',
                'releaseReason',
              ],
            });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        final TvRemoteCapabilities? caps =
            TvRemoteController.instance.capabilities;
        expect(caps, isNotNull);
        expect(caps!.protocolVersion, 1);
        expect(caps.announcesKeySources, isTrue);
        expect(caps.announcesKeyActuation, isTrue);
        expect(caps.announcesReleaseReason, isTrue);
        expect(TvRemoteController.instance.announcesKeySources, isTrue);
      });
    });

    test('a protocol version that arrives as a double is still read', () {
      fakeAsync((async) {
        // JSONMethodCodec is free to hand back 1.0 for a whole number, and did
        // on some runtimes. Reading only `int` here would report every modern
        // engine as announcing nothing — the same trap the logical key id hit.
        mockConfigureReply(() => <String, Object?>{
              'protocol': 1.0,
              'features': <String>['keySources'],
            });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        expect(TvRemoteController.instance.capabilities?.protocolVersion, 1);
      });
    });

    test('an unreadable version does not cost the capabilities beside it', () {
      fakeAsync((async) {
        mockConfigureReply(() => <String, Object?>{
              'protocol': 'one',
              'features': <String>['keySources'],
            });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        // Rejecting the whole reply here meant an engine that visibly announces
        // was reported as announcing nothing — permanently, and silently, which
        // sent every app on it down the degraded path. The version is the part
        // of this reply nothing is supposed to branch on, so it is the part
        // that gets dropped.
        expect(TvRemoteController.instance.announcesKeySources, isTrue);
        expect(TvRemoteController.instance.capabilities?.protocolVersion, isNull);
      });
    });

    test('an unreadable version is reported, not swallowed', () {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      fakeAsync((async) {
        mockConfigureReply(() => <String, Object?>{
              'protocol': 'one',
              'features': <String>['keySources'],
            });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));
      });

      expect(errors, hasLength(1));
      expect(errors.single.exception.toString(), contains('protocol'));
      expect(errors.single.library, 'flutter_tvos');
    });

    test('a reply that is not a map states nothing, and says so', () {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      fakeAsync((async) {
        mockConfigureReply(() => 'not a map');

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        expect(TvRemoteController.instance.capabilities, isNull);
        expect(TvRemoteController.instance.announcesKeySources, isFalse,
            reason: 'the handshake landed; the reply was unreadable');
      });

      expect(errors, hasLength(1));
      expect(errors.single.library, 'flutter_tvos');
    });

    test('an engine that replies nothing is not reported as malformed', () {
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      fakeAsync((async) {
        mockConfigureReply(() => null);

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        expect(TvRemoteController.instance.announcesKeySources, isFalse);
      });

      // An engine older than the reply is the documented normal path, not a
      // disagreement. Reporting it would cry wolf on every build that predates
      // the field.
      expect(errors, isEmpty);
    });

    test('one unreadable feature name does not cost the others', () {
      fakeAsync((async) {
        mockConfigureReply(() => <String, Object?>{
              'protocol': 1,
              'features': <Object?>['keySources', 7, 'releaseReason'],
            });

        TvRemoteController.instance.debugInit();
        async.elapse(const Duration(milliseconds: 300));

        final TvRemoteCapabilities? caps =
            TvRemoteController.instance.capabilities;
        expect(caps?.announcesKeySources, isTrue);
        expect(caps?.announcesReleaseReason, isTrue);
        expect(caps?.announcesKeyActuation, isFalse);
      });
    });
  });

  group('TvRemoteController stated capabilities', () {
    tearDown(TvRemoteController.instance.debugReset);

    test('forTest names the features without the wire vocabulary', () {
      TvRemoteController.instance.debugAnnounceCapabilities(
          TvRemoteCapabilities.forTest(
              announcesKeySources: true, announcesReleaseReason: true));

      expect(TvRemoteController.instance.announcesKeySources, isTrue);
      expect(TvRemoteController.instance.announcesReleaseReason, isTrue);
      expect(TvRemoteController.instance.announcesKeyActuation, isFalse,
          reason: 'a capability list is not all-or-nothing');
      expect(TvRemoteController.instance.capabilities?.protocolVersion, isNull,
          reason: 'an unreadable version must not cost the features beside it');
    });

    test('each flag maps to its own feature, and the version is carried', () {
      // Without this the actuation flag could be wired to the wrong feature
      // constant and the one positive case above would still pass, because it
      // only ever asserts that flag false.
      TvRemoteController.instance.debugAnnounceCapabilities(
          TvRemoteCapabilities.forTest(
              announcesKeyActuation: true, protocolVersion: 1));

      expect(TvRemoteController.instance.announcesKeyActuation, isTrue);
      expect(TvRemoteController.instance.announcesKeySources, isFalse);
      expect(TvRemoteController.instance.announcesReleaseReason, isFalse);
      expect(TvRemoteController.instance.capabilities?.protocolVersion, 1);
    });

    test('two capabilities compare by value, with their features unordered',
        () {
      // The use the equality was added for, and until now the one use nothing
      // exercised: an app holding "which engine am I on" compares a fresh reply
      // against the one it kept, and a reply listing the same features in
      // another order is the same engine.
      //
      // Named with strings this version does not know, deliberately: a newer
      // engine can report a feature this package has never heard of, and two
      // such replies still have to compare equal. Neither name is one of
      // `TvRemoteProtocol`'s own -- 'keySources' would have been, which is the
      // live constant, and would have made this sentence false for half its
      // data while quietly giving `kept` a real capability.
      final TvRemoteCapabilities kept = TvRemoteCapabilities(
        protocolVersion: 2,
        features: <String>{'featureFromTheFuture', 'somethingNewer'},
      );
      final TvRemoteCapabilities sameOtherOrder = TvRemoteCapabilities(
        protocolVersion: 2,
        features: <String>{'somethingNewer', 'featureFromTheFuture'},
      );

      expect(kept, sameOtherOrder);
      expect(kept.hashCode, sameOtherOrder.hashCode);
      // Unordered in the hash too, or a Set keyed on these grows an entry per
      // reply while reporting the two as equal.
      expect(<TvRemoteCapabilities>{kept, sameOtherOrder}, hasLength(1));

      expect(
        kept,
        isNot(TvRemoteCapabilities(
          protocolVersion: 3,
          features: <String>{'featureFromTheFuture', 'somethingNewer'},
        )),
        reason: 'a different protocol version is a different engine',
      );
      expect(
        kept,
        isNot(TvRemoteCapabilities(
          protocolVersion: 2,
          features: <String>{'featureFromTheFuture'},
        )),
        reason: 'a subset is not a match',
      );

      // Both directions, because `==` is not written symmetrically on its face:
      // it tests `other.features.containsAll(features)`, so which side is the
      // superset decides which clause does the work. `expect(a, isNot(b))` also
      // makes `b` the receiver, not `a` -- so asserting the superset only one
      // way round tested the subset rule twice and the length clause never.
      final TvRemoteCapabilities gainedAFeature = TvRemoteCapabilities(
        protocolVersion: 2,
        features: <String>{'featureFromTheFuture', 'somethingNewer', 'thirdThing'},
      );
      expect(kept == gainedAFeature, isFalse,
          reason: 'a reply that gained a feature is a different engine, '
              'and this is the direction an app writes');
      expect(gainedAFeature == kept, isFalse,
          reason: 'and the other way round, where containsAll alone would '
              'have said they match');

      // Two engines that both stated an unreadable version, which is the
      // commonest pair in practice and the default of `forTest`.
      expect(TvRemoteCapabilities.forTest(announcesKeySources: true),
          TvRemoteCapabilities.forTest(announcesKeySources: true));
      expect(TvRemoteCapabilities.forTest(announcesKeySources: true).hashCode,
          TvRemoteCapabilities.forTest(announcesKeySources: true).hashCode);
    });

    test('a stated null is an engine that answered and said nothing', () {
      // Not the same as no handshake, which is the one conflation the three
      // states exist to prevent.
      TvRemoteController.instance.debugAnnounceCapabilities(null);

      expect(TvRemoteController.instance.capabilities, isNull);
      expect(TvRemoteController.instance.announcesKeySources, isFalse);
      expect(TvRemoteController.instance.announcesKeyActuation, isFalse);
      expect(TvRemoteController.instance.announcesReleaseReason, isFalse);
    });

    test('debugReset puts the question back to unknown', () {
      TvRemoteController.instance.debugAnnounceCapabilities(
          TvRemoteCapabilities.forTest(announcesKeySources: true));
      TvRemoteController.instance.debugReset();

      expect(TvRemoteController.instance.announcesKeySources, isNull);
    });
  });

  group('TvRemoteController key release', () {
    Future<void> announceDown(LogicalKeyboardKey key) => _sendTouch({
          'type': 'key',
          'logical': key.keyId,
          'down': true,
          'source': 'swipe',
          'actuation': 'touch',
        });

    Future<void> announceUp(LogicalKeyboardKey key, {Object? released}) =>
        _sendTouch({
          'type': 'key',
          'logical': key.keyId,
          'down': false,
          if (released != null) 'released': released,
        });

    test('a release the viewer made is not synthetic', () async {
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'user');

      expect(releases, hasLength(1));
      expect(releases.single.key, LogicalKeyboardKey.arrowRight);
      expect(releases.single.wasSynthetic, isFalse);
      expect(releases.single.reasonName, 'user');
    });

    test('a release nothing the viewer did is synthetic', () async {
      // The case the field exists for: -detach and assistive navigation taking
      // the touch surface both release a key the viewer is still holding, and
      // a hold-to-seek told only that the key came up commits a seek nobody
      // asked for.
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'synthetic');

      expect(releases, hasLength(1));
      expect(releases.single.wasSynthetic, isTrue);
    });

    test('an engine that says nothing reads as the viewer letting go',
        () async {
      // Fail open, deliberately: a hold that completes when it should not is
      // one wrong action, but a hold that can never complete is a screen that
      // looks dead for the life of the process.
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight);

      expect(releases, hasLength(1));
      expect(releases.single.reasonName, isNull);
      expect(releases.single.wasSynthetic, isFalse);
    });

    test('a reason of the wrong type reads as the viewer letting go',
        () async {
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 7);

      expect(releases, hasLength(1));
      expect(releases.single.reasonName, isNull);
      expect(releases.single.wasSynthetic, isFalse);
    });

    test('a removed listener stops hearing about releases', () async {
      final releases = <TvKeyRelease>[];
      void listener(TvKeyRelease r) => releases.add(r);
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(listener);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'user');
      TvRemoteController.instance.removeKeyReleaseListener(listener);
      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'synthetic');

      expect(releases, hasLength(1),
          reason: 'only the release before the removal');
    });

    test('a listener that adds another from inside the callback is safe',
        () async {
      // Iterating the live list would throw here. The fan-out walks a snapshot
      // for the same reason addRawListener's does.
      final order = <String>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener((TvKeyRelease r) {
        order.add('first');
        TvRemoteController.instance
            .addKeyReleaseListener((TvKeyRelease r) => order.add('second'));
      });

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'user');

      expect(order, <String>['first'],
          reason: 'the listener added mid-callback must not run for this one');
    });

    test('a throwing listener does not starve the ones after it', () async {
      // The likely case, not the unlikely one: a synthetic release arrives
      // exactly when a view is going away, which is when `setState` after
      // `dispose` happens. Both sibling fan-outs guard against it; this one had
      // copied their snapshot without their try/catch, so the *live* screen
      // stopped hearing releases because a leaked one threw first.
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      final heard = <String>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener((TvKeyRelease r) {
        heard.add('first');
        throw StateError('setState() called after dispose()');
      });
      TvRemoteController.instance
          .addKeyReleaseListener((TvKeyRelease r) => heard.add('second'));

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'synthetic');

      expect(heard, <String>['first', 'second']);
      expect(errors, hasLength(1));
      expect(errors.single.library, 'flutter_tvos',
          reason: 'unguarded it surfaces as the services library instead, '
              'which names neither this package nor the key');
    });

    test('a down that is not literally true announces no release', () async {
      // `@(1)` instead of `@YES` on the native side is one character, and JSON
      // writes the two differently. Treated as "not true", every key *down*
      // fired the release listeners, so a hold committed at the instant it
      // began. The entry is still dropped — that half was right.
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await _sendTouch({
        'type': 'key',
        'logical': LogicalKeyboardKey.arrowRight.keyId,
        'down': 1,
        'source': 'swipe',
      });

      expect(releases, isEmpty);
      expect(TvRemoteController.instance.sourceOf(LogicalKeyboardKey.arrowRight),
          isNull);
      expect(errors, hasLength(1));
      expect(errors.single.exception.toString(), contains('down'));
    });

    test('a reason of the wrong type is reported, not just tolerated',
        () async {
      // `wasSynthetic` still reads false — fail open, as decided — but the two
      // ends disagreeing about the format is worth saying. The malformed-`down`
      // report cannot cover it: `down` is legitimately false on an up.
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previousOnError);

      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 7);

      expect(releases.single.wasSynthetic, isFalse);
      expect(releases.single.wasUserRelease, isFalse,
          reason: 'neither — nobody said, and that is a third answer');
      expect(errors, hasLength(1));
      expect(errors.single.exception.toString(), contains('released'));
    });

    test('wasUserRelease is not the negation of wasSynthetic', () async {
      // Three answers, and an app must be able to tell them apart: the viewer
      // did it, the plugin did it, nobody said. Writing `reasonName != 'user'`
      // by hand — the obvious phrasing — reads true for every engine older than
      // the field and makes the hold never complete.
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight);

      expect(releases.single.wasSynthetic, isFalse);
      expect(releases.single.wasUserRelease, isFalse);
    });

    test('the release carries the origin the hold began with', () async {
      // The entry is dropped in the same breath as the release is delivered, so
      // `originOf` answers null inside a listener. "Complete the hold only if it
      // began as a deliberate click" needs both halves at once, and this is the
      // only place it can get them.
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'user');

      expect(releases.single.origin?.source, TvKeySource.swipe);
      expect(releases.single.origin?.touchInFlight, isTrue);
      expect(
          TvRemoteController.instance.originOf(LogicalKeyboardKey.arrowRight),
          isNull,
          reason: 'which is exactly why the event has to carry it');
    });

    test('the returned disposer removes the listener', () async {
      // Removal is by closure identity, so an app that passes a lambda to add
      // and a different lambda spelling the same thing to remove leaks the
      // first one silently. The disposer cannot be mismatched.
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      final remove =
          TvRemoteController.instance.addKeyReleaseListener(releases.add);

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'user');
      remove();
      await announceDown(LogicalKeyboardKey.arrowLeft);
      await announceUp(LogicalKeyboardKey.arrowLeft, released: 'user');

      expect(releases, hasLength(1));
      expect(releases.single.key, LogicalKeyboardKey.arrowRight);
    });

    test('debugReset forgets release listeners', () async {
      final releases = <TvKeyRelease>[];
      TvRemoteController.instance.debugInit();
      TvRemoteController.instance.addKeyReleaseListener(releases.add);
      TvRemoteController.instance.debugReset();
      TvRemoteController.instance.debugInit();

      await announceDown(LogicalKeyboardKey.arrowRight);
      await announceUp(LogicalKeyboardKey.arrowRight, released: 'synthetic');

      expect(releases, isEmpty);
    });
  });

}

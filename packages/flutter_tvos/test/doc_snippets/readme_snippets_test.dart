// Compiles the two recipes the README publishes. Not a behaviour test: it
// exists so a snippet that cannot compile cannot ship.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/flutter_tvos.dart';
import 'package:flutter_tvos/src/rcu/tv_remote_channels.dart';

int pauseMenuShown = 0;
void showPauseMenu() => pauseMenuShown++;
const Widget gameView = SizedBox.shrink();

// README — "Flutter's focus under a screen reader", the in-widget recipe.
final FocusNode _tileNode = FocusNode();
void openTile() {}
const Widget artwork = SizedBox.shrink();

Widget focusFollowsCursorInOwnWidget() {
  return Semantics(
    container: true,
    button: true,
    label: 'title',
    onFocus: () => _tileNode.requestFocus(),
    child: GestureDetector(onTap: openTile, child: artwork),
  );
}

// README — "Flutter's focus under a screen reader", the wrapper.
Widget focusFollowsCursorWrapper() {
  return TvOSFollowFocusCursor(
    child: GestureDetector(onTap: openTile, child: artwork),
  );
}

// README — "Menu and Back", the Focus recipe.
Widget backViaFocus() {
  return Focus(
    onKeyEvent: (FocusNode node, KeyEvent event) {
      if (!TvKeys.back.contains(event.logicalKey)) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        showPauseMenu();
      }
      return KeyEventResult.handled;
    },
    child: gameView,
  );
}

// README — "Menu and Back", the CallbackShortcuts recipe.
Widget backViaCallbackShortcuts() {
  return CallbackShortcuts(
    bindings: <ShortcutActivator, VoidCallback>{
      for (final LogicalKeyboardKey key in TvKeys.back)
        SingleActivator(key): showPauseMenu,
    },
    child: gameView,
  );
}

/// Stands in for native announcing that [key] was released.
Future<void> _announceRelease(LogicalKeyboardKey key, String reason) async {
  final codec = TvRemoteChannels.touches.codec;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    TvRemoteChannels.touches.name,
    codec.encodeMessage(<String, Object?>{
      'type': 'key',
      'logical': key.keyId,
      'down': false,
      'released': reason,
    }),
    (_) {},
  );
}

int seeksCommitted = 0;
int seeksAbandoned = 0;
void commitSeek() => seeksCommitted++;
void abandonSeek() => seeksAbandoned++;

// README — "Which of the two silences is it?".
String describeEngine() {
  final bool? announces = TvRemoteController.instance.announcesKeySources;
  if (announces == null) {
    return 'unknown';
  } else if (!announces) {
    return 'announces nothing';
  } else {
    return 'announces';
  }
}

// README — the headline recipe, the first code an app sees in this package.
// Untested until now: the one snippet the whole feature is sold on.
int channelChanges = 0;
KeyEventResult changeChannel(LogicalKeyboardKey key) {
  channelChanges++;
  return KeyEventResult.handled;
}

final Widget player = Focus(
  onKeyEvent: TvKeyFilter.ignoringSwipes((FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return changeChannel(event.logicalKey);
  }),
  child: const SizedBox.shrink(),
);

// README — "Completing a held action". A State, because the recipe's whole
// point is that the listener is added and removed with the screen.
class SeekScreen extends StatefulWidget {
  const SeekScreen({super.key});

  @override
  State<SeekScreen> createState() => SeekScreenState();
}

class SeekScreenState extends State<SeekScreen> {
  VoidCallback? _removeReleaseListener;
  ModalRoute<dynamic>? _route;
  bool _completeOnKeyUp = false;

  @override
  void initState() {
    super.initState();
    _removeReleaseListener = TvRemoteController.instance
        .addKeyReleaseListener((TvKeyRelease release) {
      if (release.key != LogicalKeyboardKey.arrowRight) return;
      // This fan-out is process-wide. A screen covered by a pushed route is
      // not disposed, so without this gate a player under a settings sheet
      // still hears the releases the viewer makes on top of it.
      if (_route?.isCurrent == false) return;
      if (release.wasSynthetic) {
        abandonSeek();
      } else {
        commitSeek();
      }
    });
  }

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      _completeOnKeyUp =
          TvRemoteController.instance.announcesReleaseReason != true;
    } else if (event is KeyUpEvent && _completeOnKeyUp) {
      commitSeek();
    }
    return KeyEventResult.ignored;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    _removeReleaseListener?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        onKeyEvent: onKey,
        child: gameView,
      );
}

// README — the Shortcuts/Actions recipe.
class TvShortcutManager extends ShortcutManager {
  TvShortcutManager({required super.shortcuts});

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    final TvKeyOrigin? origin =
        TvRemoteController.instance.originOf(event.logicalKey);
    if (origin?.source == TvKeySource.swipe) {
      return KeyEventResult.ignored;
    }
    return super.handleKeypress(context, event);
  }
}

void main() {
  test('the README recipes compile and build', () {
    expect(backViaFocus(), isA<Focus>());
    expect(backViaCallbackShortcuts(), isA<CallbackShortcuts>());
    expect(
      TvShortcutManager(shortcuts: const <ShortcutActivator, Intent>{}),
      isA<ShortcutManager>(),
    );
  });

  // Compiling the recipe is not enough: it has to answer for the key Menu
  // actually arrives as. Bind `LogicalKeyboardKey.escape` instead, as the
  // package briefly told apps to, and the recipe compiles perfectly and never
  // fires -- no released engine has ever sent Escape for Menu.
  //
  // The events are built here rather than sent with WidgetTester.sendKeyEvent,
  // because LogicalKeyboardKey.goBack cannot be simulated on ANY platform
  // keymap — flutter_test's KeyEventSimulator has no physical key for keyId
  // 0x100001005 and asserts. That harness gap is why the README's Back recipe
  // went unverified in the first place; do not try sendKeyEvent here again.
  group('the README Back recipe answers for the key Menu sends', () {
    KeyEventResult run(KeyEvent event) {
      // Verbatim the condition the README publishes.
      if (!TvKeys.back.contains(event.logicalKey)) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) {
        showPauseMenu();
      }
      return KeyEventResult.handled;
    }

    for (final LogicalKeyboardKey key in TvKeys.back) {
      test('${key.debugName} opens the menu and is reported handled', () {
        pauseMenuShown = 0;
        final KeyEventResult down = run(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.browserBack,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
        );
        final KeyEventResult up = run(
          KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.browserBack,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
        );

        expect(pauseMenuShown, 1,
            reason: 'the menu must open for ${key.debugName}');
        expect(down, KeyEventResult.handled,
            reason: 'an unhandled down lets the engine run popRoute, which '
                'exits the app from a root route');
        expect(up, KeyEventResult.handled);
      });
    }

    test('a key that is not Back is left alone', () {
      pauseMenuShown = 0;
      final KeyEventResult result = run(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowRight,
          logicalKey: LogicalKeyboardKey.arrowRight,
          timeStamp: Duration.zero,
        ),
      );
      expect(result, KeyEventResult.ignored);
      expect(pauseMenuShown, 0);
    });

    test('and Escape is one of those keys', () {
      // The consequence the narrowing is for, rather than the membership the
      // group test already pins: in a codebase shared with desktop, Escape
      // usually means "dismiss". If it reached this handler the pause menu
      // would open on it, which is the behaviour this package advertised for a
      // release and no engine ever produced.
      pauseMenuShown = 0;
      final KeyEventResult result = run(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.escape,
          logicalKey: LogicalKeyboardKey.escape,
          timeStamp: Duration.zero,
        ),
      );
      expect(result, KeyEventResult.ignored);
      expect(pauseMenuShown, 0);
    });
  });

  group('README — completing a held action', () {
    setUp(() {
      seeksCommitted = 0;
      seeksAbandoned = 0;
      TvRemoteController.instance.debugReset();
      TvRemoteController.instance.debugInit();
    });
    tearDown(TvRemoteController.instance.debugReset);

    testWidgets('the recipe commits on a release the viewer made',
        (WidgetTester tester) async {
      await tester.pumpWidget(const SeekScreen());

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'user');

      expect(seeksCommitted, 1);
      expect(seeksAbandoned, 0);
    });

    testWidgets('and abandons on one the viewer did not',
        (WidgetTester tester) async {
      // The failure the recipe exists to prevent: a detach or assistive
      // navigation taking the surface would otherwise commit a seek nobody
      // confirmed.
      await tester.pumpWidget(const SeekScreen());

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'synthetic');

      expect(seeksCommitted, 0);
      expect(seeksAbandoned, 1);
    });

    testWidgets('the headline recipe ignores a swipe and takes a click',
        (WidgetTester tester) async {
      // The claim the README leads with, and the reason the licensee asked for
      // any of this: a thumb brushing the surface must not change channel,
      // while a deliberate click on the same arrow must.
      channelChanges = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: player,
      ));
      final FocusNode node = Focus.of(
        tester.element(find.byType(SizedBox)),
      );
      node.requestFocus();
      await tester.pump();

      TvRemoteController.instance.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.swipe);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(channelChanges, 0, reason: 'a brushed thumb is not a channel');

      TvRemoteController.instance.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.click);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(channelChanges, 1, reason: 'a deliberate click still is');
    });

    testWidgets('and ignores a release made on a route pushed over it',
        (WidgetTester tester) async {
      // The defect the route gate is in the README for. A covered screen is
      // not disposed, so it keeps hearing a process-wide fan-out: without the
      // gate the player commits a seek from a press the viewer made on the
      // settings sheet above it.
      final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF000000),
        navigatorKey: nav,
        onGenerateRoute: (RouteSettings settings) => PageRouteBuilder<void>(
          pageBuilder: (BuildContext _, Animation<double> __,
                  Animation<double> ___) =>
              const SeekScreen(),
        ),
      ));
      await tester.pumpAndSettle();

      nav.currentState!.push(PageRouteBuilder<void>(
        pageBuilder:
            (BuildContext _, Animation<double> __, Animation<double> ___) =>
                const SizedBox.shrink(),
      ));
      await tester.pumpAndSettle();

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'user');
      expect(seeksCommitted, 0,
          reason: 'the player is covered; that press was not its own');

      // And the gate opens again, or the recipe would deafen the screen for
      // good the first time anything was pushed over it.
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'user');
      expect(seeksCommitted, 1);
    });

    testWidgets('and stops listening once the screen is gone',
        (WidgetTester tester) async {
      await tester.pumpWidget(const SeekScreen());
      await tester.pumpWidget(const SizedBox.shrink());

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'synthetic');

      expect(seeksAbandoned, 0,
          reason: 'dispose must remove the listener, or it outlives the screen');
    });

    // Install a handshake reply, so `announcesReleaseReason` answers something
    // other than "not yet". `debugAnnounceCapabilities` is the short way to the
    // same state; the handshake is used here on purpose, because these cases
    // stand behind what the README promises an app, and the handshake is the
    // path the production code takes to get there. Not the path an app's own
    // test takes -- this reaches it through `debugInit` and a hand-built reply,
    // and both the channel name and the reply's shape are internal to this
    // package, which is exactly why `debugAnnounceCapabilities` exists.
    Future<void> handshake(
      WidgetTester tester, {
      required List<String> features,
    }) async {
      TvRemoteController.instance.debugReset();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteChannels.button,
              (MethodCall call) async {
        if (call.method != 'configure') {
          return null;
        }
        return <String, Object?>{'protocol': 1, 'features': features};
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteChannels.button, null);
      });
      TvRemoteController.instance.debugInit();
      await tester.pump();
    }

    testWidgets('an engine that announces nothing still completes the hold',
        (WidgetTester tester) async {
      // The worst thing this recipe can do, and the reason it has a second
      // path at all. An engine built before the feature does not send a
      // release with an unnamed reason -- it sends no release announcement, so
      // the listener never runs. Gated on it alone the seek is never
      // committed: the progress ring stays full and the screen reads as dead.
      // That is every engine released so far.
      await handshake(tester, features: const <String>[]);
      expect(TvRemoteController.instance.announcesReleaseReason, isFalse,
          reason: 'precondition: the engine has answered, and said no');

      await tester.pumpWidget(const SeekScreen());
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);

      expect(seeksCommitted, 1,
          reason: 'with nothing to announce the release, the raw up is all '
              'there is to complete on');
      expect(seeksAbandoned, 0);
    });

    testWidgets('and an engine that announces does not complete it twice',
        (WidgetTester tester) async {
      // The other half of the gate. Completing on the up as well would commit
      // one hold twice wherever the announcement does arrive, and on a
      // synthetic release it would commit the seek the recipe exists to
      // abandon.
      await handshake(tester, features: const <String>['releaseReason']);
      expect(TvRemoteController.instance.announcesReleaseReason, isTrue,
          reason: 'precondition: this engine does announce');

      await tester.pumpWidget(const SeekScreen());
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(seeksCommitted, 0,
          reason: 'the announcement is coming; the raw up must stay out of it');

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'synthetic');
      expect(seeksAbandoned, 1);
      expect(seeksCommitted, 0);
    });

    test('the engine-capability recipe reads all three states', () {
      // Only the unknown state is reachable without a handshake; the other two
      // are covered in tv_remote_controller_test.dart. This pins that the
      // README branch compiles and that its null case is the default.
      expect(describeEngine(), 'unknown');
    });
  });

  // Its own group on purpose: this is the recipe an app writes, and an app
  // writing it does not call `debugInit`. Arming the handshake here would leave
  // a watchdog pending past the test body and fail the binding's own invariant
  // check instead of the claim below.
  group('README — testing the recipe in your app', () {
    setUp(() {
      seeksCommitted = 0;
      seeksAbandoned = 0;
      TvRemoteController.instance.debugReset();
    });
    tearDown(TvRemoteController.instance.debugReset);

    testWidgets('the testing recipe the README publishes needs no handshake',
        (WidgetTester tester) async {
      // The published snippet drove the release through
      // `debugAnnounceKeyRelease` but never told the controller which engine it
      // was pretending to be, so the recipe's gate read null, took its fallback
      // path, and committed the seek on the raw key up -- the one outcome the
      // snippet claims to demonstrate the absence of. This is the snippet as it
      // now reads, and every call in it is one an app can reach.
      TvRemoteController.instance.debugAnnounceCapabilities(
          TvRemoteCapabilities.forTest(announcesReleaseReason: true));
      expect(TvRemoteController.instance.announcesReleaseReason, isTrue,
          reason: 'precondition: no handshake, and the engine is stated anyway');

      await tester.pumpWidget(const SeekScreen());
      await tester.pump();

      TvRemoteController.instance.debugAnnounceKeySource(
          LogicalKeyboardKey.arrowRight, TvKeySource.click);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(seeksCommitted, 0,
          reason: 'the gate is latched at the down: the raw up stays out of it');

      TvRemoteController.instance.debugAnnounceKeyRelease(
          LogicalKeyboardKey.arrowRight, synthetic: true);
      await tester.pump();

      expect(seeksAbandoned, 1);
      expect(seeksCommitted, 0);
    });
  });

}

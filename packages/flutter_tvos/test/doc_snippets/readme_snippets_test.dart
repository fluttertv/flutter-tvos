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

// README — "Completing a held action". A State, because the recipe's whole
// point is that the listener is added and removed with the screen.
class SeekScreen extends StatefulWidget {
  const SeekScreen({super.key});

  @override
  State<SeekScreen> createState() => SeekScreenState();
}

class SeekScreenState extends State<SeekScreen> {
  late final TvKeyReleaseListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = (TvKeyRelease release) {
      if (release.key != LogicalKeyboardKey.arrowRight) return;
      if (release.wasSynthetic) {
        abandonSeek();
      } else {
        commitSeek();
      }
    };
    TvRemoteController.instance.addKeyReleaseListener(_listener);
  }

  @override
  void dispose() {
    TvRemoteController.instance.removeKeyReleaseListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => gameView;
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

  // Compiling the recipe is not enough: binding one Back key instead of both
  // compiles perfectly and still leaves Back dead on every engine through
  // 3.44.8, which is the defect this test exists to prevent.
  //
  // The events are built here rather than sent with WidgetTester.sendKeyEvent,
  // because LogicalKeyboardKey.goBack cannot be simulated on ANY platform
  // keymap — flutter_test's KeyEventSimulator has no physical key for keyId
  // 0x100001005 and asserts. That harness gap is why the README's Back recipe
  // went unverified in the first place; do not try sendKeyEvent here again.
  group('the README Back recipe answers for every engine', () {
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
            physicalKey: PhysicalKeyboardKey.escape,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
        );
        final KeyEventResult up = run(
          KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.escape,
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

    testWidgets('and stops listening once the screen is gone',
        (WidgetTester tester) async {
      await tester.pumpWidget(const SeekScreen());
      await tester.pumpWidget(const SizedBox.shrink());

      await _announceRelease(LogicalKeyboardKey.arrowRight, 'synthetic');

      expect(seeksAbandoned, 0,
          reason: 'dispose must remove the listener, or it outlives the screen');
    });

    test('the engine-capability recipe reads all three states', () {
      // Only the unknown state is reachable without a handshake; the other two
      // are covered in tv_remote_controller_test.dart. This pins that the
      // README branch compiles and that its null case is the default.
      expect(describeEngine(), 'unknown');
    });
  });

}

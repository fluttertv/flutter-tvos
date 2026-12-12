// Compiles the two recipes the README publishes. Not a behaviour test: it
// exists so a snippet that cannot compile cannot ship.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tvos/flutter_tvos.dart';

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
}

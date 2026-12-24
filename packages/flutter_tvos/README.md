# flutter_tvos

Platform detection and utilities for Flutter apps running on Apple TV (tvOS).

Part of the [flutter-tvos](https://fluttertv.dev) project — an open-source Flutter embedder for Apple TV.

## Features

- Detect if the app is running on tvOS
- Query tvOS version, device model, and machine identifier
- Check device capabilities: 4K, HDR, multi-user support
- Get display resolution
- **Synchronous API** — powered by dart:ffi, zero async overhead
- **Siri Remote extras** — tuning for how the remote maps to keys (repeat
  speed, touchpad dead zone, swipe thresholds), raw-touch and high-level
  swipe listeners, and [where a key came
  from](#where-a-key-came-from-swipe-click-button) — a swipe and a click send
  the same arrow key. Basic focus navigation needs no package —
  the engine provides it (see [Remote Control](#remote-control-siri-remote))
- **Focus under a screen reader** — let Flutter's focus follow the tvOS focus
  cursor, so Select activates the widget the viewer was read (see [Flutter's
  focus under a screen reader](#flutters-focus-under-a-screen-reader))
- **Title-safe insets** — remove the band UIKit reports on tvOS and nowhere
  else, and apply it where the design wants it (see [The title-safe
  area](#the-title-safe-area))

## Getting Started

Add `flutter_tvos` to your `pubspec.yaml`:

```yaml
dependencies:
  flutter_tvos: ^1.2.0
```

## Usage

```dart
import 'package:flutter_tvos/flutter_tvos.dart';

// Check if running on tvOS
if (TvOSInfo.isTvOS) {
  print('Running on Apple TV!');
}

// Get platform details
final version = TvOSInfo.tvOSVersion;   // "18.4"
final model   = TvOSInfo.deviceModel;   // "Apple TV"
final machine = TvOSInfo.machineId;     // "AppleTV14,1"

// Check capabilities
final is4K      = TvOSInfo.supports4K;       // true/false
final isHDR     = TvOSInfo.supportsHDR;      // true/false
final multiUser = TvOSInfo.supportsMultiUser; // true (tvOS 14+)

// Display info
final width  = TvOSInfo.displayWidth;      // 3840
final height = TvOSInfo.displayHeight;     // 2160
final res    = TvOSInfo.displayResolution; // "3840x2160"

// Check simulator
final isSim = TvOSInfo.isSimulator; // true/false
```

### Adaptive UI Example

```dart
Widget build(BuildContext context) {
  if (TvOSInfo.isTvOS) {
    return TvLayout(child: content);    // TV-optimized layout
  }
  return MobileLayout(child: content); // Standard mobile layout
}
```

## Remote Control (Siri Remote)

The **tvOS engine** wires the Apple TV remote to Flutter's standard focus
system. Swipes and button presses become keyboard events
(`arrowLeft/Right/Up/Down`, `select`, etc.) which flow through
`Focus`/`Shortcuts`/`Actions` exactly like arrow keys on a physical
keyboard would.

### Do you need this package for remote navigation?

**No.** Remote navigation is delivered by the engine, not by this package. An
app that only uses `Focus`, `FocusTraversal`, `Shortcuts`, `Actions`, buttons,
lists and other standard focusable widgets responds to the Siri Remote with
`flutter_tvos` not even in its `pubspec.yaml`. Everything under "What works out
of the box" below is engine-side and needs no Dart dependency.

Reach for this package when you want to:

- **tune** how the remote is translated into keys — repeat speed, touchpad
  dead zone, swipe thresholds (see [Tuning](#tuning));
- consume the **analog touchpad** as coordinates rather than keys
  (`addRawListener`);
- consume **swipes** as direction + magnitude events (`addSwipeListener`).

The raw touch stream is the one feature that genuinely requires the package:
the engine holds touch forwarding back until Dart completes the `configure`
handshake, which `TvRemoteController.init()` performs. Key events are not
gated that way and flow regardless.

Call `TvRemoteController.instance.init()` once in `main()` when you use any
`TvRemoteController` API — `config`, `addRawListener` and `addSwipeListener`,
and equally `sourceOf`, `originOf`, `addKeyReleaseListener` and the
`announces*` getters. Without it the touch channel is never attached, so no
provenance is read: the sources answer `null`, release listeners never fire,
and off tvOS the capability getters stay `null` instead of settling on `false`.
`init()` is idempotent, attaches the Dart touch channel on tvOS, and is a no-op
on other platforms.

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_tvos/flutter_tvos.dart';

void main() {
  TvRemoteController.instance.init();
  runApp(const MyApp());
}
```

### What works out of the box

All of the following is engine-side — it works with or without this package:

- Swipes Up/Down/Left/Right on Siri Remote → arrow keys
- Select button → `LogicalKeyboardKey.enter` — activates focused
  buttons / list items through Flutter's default `ActivateIntent`
  binding, matching Flutter Android / flutter-tizen behavior
- Menu button (Back on the second-generation Siri Remote) →
  `LogicalKeyboardKey.goBack` key event, then, on release and only if
  nothing handled the key, `flutter/navigation popRoute` →
  `Navigator.maybePop` (see [Menu and Back](#menu-and-back))
- Play/Pause → `LogicalKeyboardKey.mediaPlayPause`
- Long-press in a direction → auto-repeat arrow key at ~80 ms intervals
- External game controllers (MFi) with a directional pad
- Lock-screen media commands (play, pause, seek, stop, toggle) are
  forwarded through `flutter/keyevent` so any widget reacting to
  `LogicalKeyboardKey.mediaPlay` / `mediaPause` / `mediaFastForward`
  / `mediaRewind` / `mediaStop` / `mediaPlayPause` is triggered with
  no app-level wiring

### Menu and Back

The Menu button (Back on the second-generation Siri Remote) reaches
Flutter in two steps:

1. A key event on `flutter/keyevent`: `LogicalKeyboardKey.goBack` down,
   then up. This is the logical key Flutter reports for Android's Back
   key (key code 4), so a `goBack` handler written for Android TV also
   matches Menu here. `TvKeys.back` holds it.
2. When the button is released, and only if nothing reported the key
   down or the key up as handled, the engine sends `popRoute` on
   `flutter/navigation`. Flutter turns that into `Navigator.maybePop`,
   so `PopScope`, dialogs and pushed routes behave as with Android's
   back button. On the root route with nothing to pop, Flutter calls
   `SystemNavigator.pop()` and the app goes to the Home screen. It is
   suspended, not terminated; reopening it resumes it.

Step 1 arrives from flutter-tvos 1.12.2 onward. Up to 1.12.1 the engine sent
only step 2 — no key event for Menu at all — so the recipe below never fires
there, while Back itself still works by falling through to
`Navigator.maybePop`. An app that must open its own pause menu on an older
engine has nothing to bind: upgrade the toolchain rather than add a key.
`TvKeys.back` holds `goBack` alone because no released engine has ever sent
any other key for Menu, 1.12.1 included — its encoding table carried a row
mapping the name to Escape, which is where the belief came from, and nothing
could reach it.

Flutter binds nothing to `goBack` by default, so an app that does not
handle it gets step 2 on every press.

To handle Menu yourself, report `goBack` as handled while focus is
inside your widget:

```dart
Focus(
  onKeyEvent: (node, event) {
    if (!TvKeys.back.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      showPauseMenu();
    }
    return KeyEventResult.handled;
  },
  child: gameView,
)
```

Binding the wrong constant is the mistake that costs the most here. Name
`LogicalKeyboardKey.escape`, as this package wrongly advised for a release,
and the handler compiles and never runs: the press is never reported handled,
step 2 runs, and on a root route — which the player screen is in most live-TV
apps — Flutter calls `SystemNavigator.pop()`. The viewer presses Back
expecting the guide and gets the tvOS Home screen. Bind `TvKeys.back` and the
question does not arise.

A `Shortcuts` or `CallbackShortcuts` binding works as well — it handles
the key down, which is enough — and iterating the group keeps it correct if
the group ever grows:

```dart
CallbackShortcuts(
  bindings: <ShortcutActivator, VoidCallback>{
    for (final LogicalKeyboardKey key in TvKeys.back)
      SingleActivator(key): showPauseMenu,
  },
  child: gameView,
)
```

A screen that handles `goBack` owns the press: the engine sends no `popRoute` and nothing pops. On the app's
top-level screen that means Menu no longer leaves the app. Apple's
Human Interface Guidelines treat the Home screen as the parent of an
app's top level; the exception they name is active gameplay, where Back
opens a pause menu instead.

Holding Menu is tvOS's own gesture for going to the Home screen, and
tvOS decides when a press counts as a hold. With simulated remote
presses on an Apple TV 4K running tvOS 27.2, a hold of about 0.8 s or
longer never reached the app as a key and nothing popped, while a
0.3 s hold arrived on release and popped once.

The engine sends every press that tvOS reports as Menu this way. A
hardware keyboard's Escape key or a game controller's B or Menu button
may be reported as Menu; those then arrive as `goBack` as well, not as
`escape` or `gameButtonB` as on Android.

flutter-tvos 1.12.1 and earlier sent only `popRoute`, when the button
went down, and no key event.

### Tuning

All tuning lives on `TvRemoteConfig`. Assigning a new config after
initialization ships the values to the native engine plugin (via a
method-channel call); mutations take effect on the next input event.
Assigning config before `init()` is also supported: the value is stored
locally and pushed once when `init()` runs.

```dart
// Tuning before init (applied on initialization)
void main() {
  TvRemoteController.instance.config = const TvRemoteConfig(
    shortSwipeThreshold: 0.4,
    fastSwipeThreshold: 0.6,
    dpadDeadZone: 0.6,
    continuousSwipeMoveThreshold: 4,
    keyRepeatInitialDelay: Duration(milliseconds: 450),
    keyRepeatInterval: Duration(milliseconds: 100),
  );
  TvRemoteController.instance.init();
  runApp(const MyApp());
}
```

You can also assign `config` later, such as from `initState`, if the values
depend on app state; after initialization, changes are pushed to native
immediately.

All fields have sensible defaults so apps that never touch `config`
behave identically to the stock configuration.

### Raw touch listener (video players, custom swipe zones)

Requires `TvRemoteController.instance.init()` in `main()`.

```dart
TvRemoteController.instance.addRawListener((event) {
  if (event.phase == TvRemoteTouchPhase.move && isInPlayerArea(event)) {
    seekVideo(event.x);
  }
});
```

### Swipe listener (high-level direction + magnitude)

Requires `TvRemoteController.instance.init()` in `main()`.

For consumers that just want "user swiped left/right/up/down" without
hand-rolling a detector, subscribe at the swipe-event level:

```dart
TvRemoteController.instance.addSwipeListener((event) {
  if (event.direction == TvDirection.right && event.isFast) {
    seekVideo(seconds: 30);
  }
});
```

`SwipeEvent` carries `direction` (left/right/up/down), `magnitude`
(`max(|dx|, |dy|)` in normalized view space, `-1` to `1`), and `isFast`
(true when magnitude crosses `fastSwipeThreshold` from `TvRemoteConfig`).

Raw `addRawListener` callbacks still receive every touch point in
parallel — the two layers are independent.

### Where a key came from (swipe, click, button)

Requires `TvRemoteController.instance.init()` in `main()`.

A swipe across the touch surface and a click near its edge produce the *same*
arrow key, so the key event alone cannot tell them apart. That matters wherever
a light, accidental touch must not do what a deliberate click does — not
changing channel during live TV is the case this was built for.

The shortest fix is to wrap the handler you already have, so the arrows you
want to ignore never reach it:

```dart
Focus(
  onKeyEvent: TvKeyFilter.ignoringSwipes((node, event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return changeChannel(event.logicalKey);
  }),
  child: player,
)
```

`TvKeyFilter` adds no widget and no `FocusNode`, and does not consume what it
filters: a filtered key returns `KeyEventResult.ignored`, carries on through
the rest of the chain, and still moves focus. The swipe should still move the
selection — it just should not change the channel.

With `Shortcuts` and `Actions` there is nothing to wrap, and asking about a key
constant inside the `Action` does not work: `Action.invoke` receives no
`KeyEvent`, and an `Intent` bound to two keys cannot tell you which one fired.
Filter one level up, in `ShortcutManager.handleKeypress`, which still has the
event:

```dart
class TvShortcutManager extends ShortcutManager {
  TvShortcutManager({required super.shortcuts});

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    final TvKeyOrigin? origin =
        TvRemoteController.instance.originOf(event.logicalKey);
    if (origin?.source == TvKeySource.swipe) {
      return KeyEventResult.ignored; // a brush of the pad: let traversal have it
    }
    return super.handleKeypress(context, event);
  }
}
```

Return `ignored`, never `handled`: the key must carry on to focus traversal, or
the remote stops moving the selection.

There is no app-wide filter, by design.
`FocusManager.instance.addEarlyKeyEventHandler` is the only process-wide
install point, and a handler there must return `KeyEventResult.ignored` too —
which passes the key on rather than suppressing it. Anything that suppressed a
key globally would suppress focus traversal with it. Provenance is consulted
where the action is decided, not centrally.

#### The sources

| `TvKeySource` | What it is | Which keys |
| --- | --- | --- |
| `swipe` | A swipe across the touch surface | the four arrows |
| `click` | The touch surface pressed in | `enter`, or `arrowLeft`/`arrowRight` when biased off-centre |
| `press` | A physical button | the outer ring's arrows, `pageUp`/`pageDown`, Play/Pause, and Menu as `goBack` |
| `media` | Not the remote: Siri, Control Centre, Now Playing | the transport keys |

Deliberately not a closed set. These names arrive from the native plugin,
which ships inside the engine and is versioned separately from this package,
so a newer engine can name a source this package has never heard of. Switch on
them, by all means — just do not assume the list is complete.

Two surprises in that table are worth saying out loud. A click can arrive as an
**arrow** rather than as Select, which is exactly why a click and a swipe
collide — but only ever as `arrowLeft` or `arrowRight`. The bias reads one
number, the last horizontal position reported by the attached game
controller's d-pad, and compares it against `dpadDeadZone`; there is no
vertical equivalent, so a click never becomes `arrowUp` or `arrowDown`. With no
controller attached that number stays zero and every click is `enter`. And the
clickpad press and the physical Select button are indistinguishable: both are
`click`, both are `enter`.

`TvKeys` groups the keys by meaning — `TvKeys.directional`, `TvKeys.select`,
`TvKeys.back`, `TvKeys.playToggle`, `TvKeys.transport`, `TvKeys.paging` — and
membership is necessary, not sufficient. An arrow is in `TvKeys.directional`
whether it was swiped or clicked, so the group has to be read together with
the source. `TvKeys.select` holds `enter` alone, because
`LogicalKeyboardKey.select` never arrives; `TvKeys.playToggle` holds
`mediaPlayPause` alone, because "Siri, pause" arrives as the directional
`mediaPause` and an app treating that as a toggle would start playback.

One caveat if the app also ships on Android TV, and it is the only group with
this problem. `TvKeys.back` needs no caveat: Android TV's Back is
`KEYCODE_BACK`, which Flutter also reports as `goBack`, so the one member
serves both fleets. `TvKeys.select` cannot: Android TV's OK button is
`KEYCODE_DPAD_CENTER`, which Flutter encodes as `LogicalKeyboardKey.select`,
while this plugin sends `enter`. Accept both keys where you handle
activation — the group holds only what this plugin sends, deliberately, so it
cannot carry Android's spelling for you.

#### Was a finger on the remote?

`originOf` answers both halves at once:

```dart
final origin = TvRemoteController.instance.originOf(event.logicalKey);
origin?.source;        // TvKeySource.click
origin?.touchInFlight;  // true: a finger was on the surface when the key was made
```

`touchInFlight` answers what the source cannot. A press of the touch surface and
a game controller's primary button arrive as the same key with the same source,
and only one of them had a finger on a surface. It is three-valued: `null`
means the plugin said nothing, or said something this version does not
recognise — a future value reads as `null` rather than as the wrong one of the
two. `originOf` also keeps answering under an engine newer than this package:
the source reads `null` there while `touchInFlight` still reports the finger.

#### What produces no key at all

- **A tap.** Touching and lifting without moving produces no key. Raw touch
  events arrive, and nothing else does.
- **A swipe that has not committed.** The native detector needs
  `continuousSwipeMoveThreshold` consecutive same-direction samples (default 3)
  before it emits an arrow, so a short drag produces raw touches and no key.
- **A swipe, while VoiceOver or Switch Control is running.** The plugin stops
  feeding the touch surface to its swipe detector then, leaving the assistive
  technology's own navigation alone, while raw touch events keep flowing. The
  engine's `accessibleNavigation` flag is true for either of the two, so it is
  not a VoiceOver check. Note the scope: the gate sits on the *touch* path
  only. The outer ring's arrows, the page buttons, Menu and the media commands
  are physical buttons and still produce their keys while assistive navigation
  runs, so an app that needs to stand aside completely has to suppress those
  itself.

#### Timing and lifecycle

The source is announced immediately *before* its key on the way down, because
afterwards it would be useless — `Focus.onKeyEvent` has already run — and
immediately *after* its key on the way up, so a `KeyUpEvent` handler can still
read it. The `click_s` touch phase is the other way round: it is sent after its
key, as the opening bracket of the press rather than as provenance.

A click never auto-repeats while held. A held swipe and a held arrow on the
outer ring both do, and a repeat announces nothing — the entry the original
down left behind still stands, so `sourceOf` answers for a `KeyRepeatEvent` as
much as for the down. Reading does not consume it, so more than one handler may
ask.

That rule has a consequence worth knowing, because it is the one case where
`sourceOf` answers about an earlier action than the one the user just took. A
key already held by one surface and then produced by another is a *repeat* as
far as the framework is concerned, so nothing is announced and the first
surface's source stands. Swipe to the right edge until the arrow starts
repeating, keep your thumb there and press the pad in: the click lands on an
`arrowRight` the swipe already holds, and `sourceOf` still answers `swipe`.
`TvKeyFilter.ignoringSwipes` therefore filters that deliberate click. Read the
record as "the source of the down that actually went out", not "what is
producing this key now". If an app needs the stricter reading, bind the centre
of the pad rather than the edge — a click away from the edge is `enter`, which
no swipe holds.

The same rule covers a case with no escape hatch. A directional button on the
outer ring *is* an edge of the touch surface, so a thumb is on the pad whenever
one is held, and a thumb that drifts can commit the same arrow a swipe would.
Either input can open the key and the other can carry it to the end, in both
orders, and the key stays down for as long as *anyone* is holding it — the up
arrives only when the last of them lets go. Nothing is announced when a hold
changes hands, so `sourceOf` names the input that opened it for the whole of
it, and so does `TvKeyRelease.origin`.

A source test therefore decides once, at the down, and that decision stands for
every repeat in the hold, including the part a deliberate button press is
carrying. A viewer who brushes the pad and then holds the ring button sees the
filtered action stay filtered until they let go and press again. Filtered keys
still return `KeyEventResult.ignored`, so focus still moves; what is suppressed
is your handler, for one hold.

A click reports no position. `click_s` and `click_e` carry `x` and `y` like
every other touch message, but always as `0.0` — the centre of the pad, not
where it was pressed. If you need the press location, track the last `move`
yourself.

When the view controller goes away, the plugin releases every key it was
holding and reports each release, so nothing is left looking pressed. A click
in flight is closed properly too: its key's release is followed by a `click_e`,
so the bracket an app opened on `click_s` is always closed. What does *not*
arrive is the touch's own end — no `ended` and no `cancelled` phase for a
gesture that was in flight. A raw listener holding gesture state of its own
should reset it when the app is detached rather than wait for an end that is
not coming.

#### `null` means cannot say

Not "not a swipe":

- the key is no longer held;
- nothing announced it, because this plugin announces only the keys it
  synthesises itself. Which keys a hardware keyboard produces on tvOS is not
  something this package has measured, so do not rely on it either way;
- the native `configure` handshake has not been acknowledged yet, or never was
  — until it is, the plugin's channel stays shut and nothing arrives at all.

Decide deliberately what a screen does with `null`. Treating it as one
particular source is how the accidental-touch bug comes back.

#### Which of the two silences is it?

`null` from `sourceOf` covers both "this key was not ours" and "this engine
never announces at all", and on a mixed engine fleet those need different
behaviour. `announcesKeySources` separates them, and has three states on
purpose:

```dart
final bool? announces = TvRemoteController.instance.announcesKeySources;
if (announces == null) {
  // The handshake has not landed and has not been given up on. Conclude
  // nothing from a null source yet.
} else if (!announces) {
  // Nothing is coming, for one of three reasons: this engine never announces,
  // the handshake was given up on after its attempt budget drained, or this is
  // not tvOS and no plugin will ever answer. `TvOSInfo.isTvOS` tells the last
  // apart; the first two are a wrong engine either way. Fall back for good —
  // raising `continuousSwipeMoveThreshold` is the blunt alternative below.
} else {
  // It announces, so a null source means one of the three things above.
}
```

`capabilities` carries the detail — the protocol version and the feature names
the engine gave, verbatim. Prefer the feature names to a version comparison: a
version asks "is this engine new enough", which stops being the right question
the first time one capability ships without another.

#### Completing a held action

Do not complete a hold on the raw `KeyUpEvent`. Several things release a key
the viewer is still holding, and Flutter is told about those exactly as it is
told about a release the viewer made:

- the view controller going away, which releases every held key;
- VoiceOver or Switch Control coming on mid-drag and taking the touch surface;
- UIKit cancelling the gesture — Siri, a system overlay, the screen saver, the
  gesture losing to another recognizer, or an embedded platform view taking
  the touch;
- the app going to the background, which releases every key still held.

A hold-to-seek or a press-and-hold progress ring that commits on the up
therefore commits one the viewer never confirmed.

Filter a held action differently from an instantaneous one. An instantaneous
action — change the channel, open a menu — decides at the down, and there the
source is the only thing that separates a deliberate press from a thumb
brushing the pad. A held action should not be filtered at the down at all: a
hold can change hands, so the source recorded there does not answer who is
driving it now, and filtering there is what makes such a hold unrecoverable.

Gate it on the hold instead. A `KeyRepeatEvent` cannot arrive before
`TvRemoteConfig.keyRepeatInitialDelay` — 400 ms by default — and a brush of the
pad is long gone by then, so the first repeat is itself the test of whether the
viewer meant it. Start the hold on that repeat, and decide at the release on
`wasSynthetic` alone.

*Backgrounding* is the one on that list with a measurement behind it. With an arrow
held, tvOS released it 7.2 seconds before the key was physically let go — at
`AppLifecycleState.inactive`, a full second before `hidden` and `paused`, so an
app is told the key is up while it is still on screen. The release carried the
synthetic reason rather than the viewer's, which is what lets a listener tell
the two apart.

Measured on the tvOS 18.5 Simulator (Apple TV 4K, 3rd generation) with the key
driven as a directional press. A swipe-driven arrow reaches the key through a
different path in this plugin and has not been measured.

`addKeyReleaseListener` is the seam that can say which it was. It has to be a
callback and not a lookup: native announces an up *after* the key event, so a
`KeyUpEvent` handler can still read the origin, and the reason arrives one
message later. The release carries the origin the hold began with, because by
the time a listener runs the record is already gone.

```dart
VoidCallback? _removeReleaseListener;
ModalRoute<dynamic>? _route;

/// Whether this hold has to be completed on the raw up because no release
/// announcement is coming. Decided when the hold begins — see below.
bool _completeOnKeyUp = false;

@override
void initState() {
  super.initState();
  _removeReleaseListener =
      TvRemoteController.instance.addKeyReleaseListener((TvKeyRelease release) {
    if (release.key != LogicalKeyboardKey.arrowRight) return;
    // This fan-out is process-wide. A screen covered by a pushed route is not
    // disposed, so without this gate a player under a settings sheet still
    // hears the releases the viewer makes on top of it — and commits a seek.
    if (_route?.isCurrent == false) return;
    if (release.wasSynthetic) {
      _abandonSeek();   // the input was taken away mid-hold
    } else {
      _commitSeek();    // the viewer let go
    }
  });
}

/// Wire this into the `Focus` that holds the seek control.
KeyEventResult onKey(FocusNode node, KeyEvent event) {
  if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
    return KeyEventResult.ignored;
  }
  if (event is KeyDownEvent) {
    // Latched at the down, not read at the up: a handshake landing mid-hold
    // would otherwise let the listener and this method both complete one press.
    _completeOnKeyUp =
        TvRemoteController.instance.announcesReleaseReason != true;
  } else if (event is KeyUpEvent && _completeOnKeyUp) {
    // Nothing is going to announce this release, so the listener above will
    // never run for it. Commit here and accept that an interrupted hold
    // commits too — the alternative is a hold that never completes at all.
    _commitSeek();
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
```

`addKeyReleaseListener` returns its own removal, and that is the removal to
use: `removeKeyReleaseListener` matches by closure identity, so passing a
lambda to one and a *differently written* lambda to the other leaks the first
one without a word.

`wasSynthetic` is `false` for a release the viewer made and also `false` for a
reason this version cannot name. That asymmetry is deliberate: a hold that
completes when it should not is one wrong action, but a hold that can never
complete is a screen that looks dead.

**The asymmetry does not cover the case that matters most, which is why the
recipe above has a second path.** An engine built before this feature does not
send a release with an unnamed reason — it sends no release announcement at
all. `addKeyReleaseListener` then never fires, so a hold gated on it alone
never completes: the progress ring stays full and the seek is never committed.
The announcement arrives with the engine that ships this feature, and against
an engine without it `announcesReleaseReason` answers `false`. Read the flag
rather than a version number — the engine is versioned separately from this package, so the
package version an app reads says nothing about which engine it got — and note
that `wasSynthetic` reading `false` is no help for a callback that does not
run. The gate is what makes the recipe fail open rather than
fail closed, in the one direction that produces a screen the viewer reads as
broken.

Read `TvRemoteController.instance.announcesReleaseReason`, not
`capabilities?.announcesReleaseReason`. `capabilities` is null for an engine
that answered the handshake with nothing, so reading the flag off it collapses
"the handshake has not landed" into "this engine says nothing" — the very two
the controller getter exists to keep apart.

#### Testing it in your app

Drive `debugAnnounceKeySource` rather than crafting a channel message: the wire
format is internal to this package and free to change. `debugAnnounceKeyRelease`
is the release — it drops the record *and* tells the release listeners, which is
what `debugForgetKeySource` does not do — and `touchInFlight:` sets the actuation
if your branch reads it.

Reading the record needs no handshake, so these tests do not call `debugInit`.
Neither does stating the engine: a test whose screen gates on
`announcesReleaseReason` — the hold recipe above does — says which engine it is
pretending to be with `debugAnnounceCapabilities`. Avoid `debugInit` unless the
test is about the handshake itself, because it arms a watchdog that outlives the
test body and fails the binding's own check rather than your assertion.

```dart
testWidgets('a swiped arrow does not change channel', (tester) async {
  addTearDown(TvRemoteController.instance.debugReset);
  await tester.pumpWidget(const MyPlayer());

  TvRemoteController.instance.debugAnnounceKeySource(
      LogicalKeyboardKey.arrowRight, TvKeySource.swipe);
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);

  expect(find.text('BBC One'), findsOneWidget);
});

testWidgets('a seek the viewer never confirmed is abandoned', (tester) async {
  addTearDown(TvRemoteController.instance.debugReset);
  // Before the key down, because the recipe latches its gate there. Left
  // unsaid, `announcesReleaseReason` is null, the recipe takes its fallback
  // path, and the seek commits on the raw key up instead.
  TvRemoteController.instance.debugAnnounceCapabilities(
      TvRemoteCapabilities.forTest(announcesReleaseReason: true));
  await tester.pumpWidget(const MyPlayer());

  TvRemoteController.instance.debugAnnounceKeySource(
      LogicalKeyboardKey.arrowRight, TvKeySource.click);
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  TvRemoteController.instance.debugAnnounceKeyRelease(
      LogicalKeyboardKey.arrowRight, synthetic: true);
  await tester.pump();

  expect(find.text('00:00'), findsOneWidget);
});
```

#### On an engine build without the announcements

They come from the engine's remote plugin, so on an engine that predates them
`sourceOf` answers `null` for every key — which is the other reason `null` must
not be read as "not a swipe". The blunt alternative there is
`continuousSwipeMoveThreshold` (default 3): the number of consecutive
same-direction touch samples the native detector needs before it commits to an
arrow at all. Raising it makes a light touch far less likely to produce one,
and delays a deliberate swipe by the same amount.

## The title-safe area

UIKit reports title-safe insets on tvOS — 80 on the left and right, 60 on the
top and bottom — where Android TV reports none. A layout shared between the two
gets the band on tvOS only, and a `ScrollView` whose own `padding` is null
consumes those insets along its main axis, which is what puts an unexpected
band at the two ends of a `ListView`.

`TvOSRemoveTitleSafePadding` reports zero padding to the subtree, and
`kTvOSTitleSafeInsets` puts the inset back where the design actually calls for
it:

```dart
MaterialApp(
  builder: (BuildContext context, Widget? child) =>
      TvOSRemoveTitleSafePadding(child: child!),
  home: Padding(padding: kTvOSTitleSafeInsets, child: ...),
)
```

`SafeArea` stops adding the reported padding underneath that widget, so an app
that relies on it should apply `kTvOSTitleSafeInsets` itself. On tvOS that makes
it a no-op outright; elsewhere a `SafeArea(maintainBottomViewPadding: true)`
still honours whatever `viewPadding` exceeds `padding`, which is the keyboard
case.

It is not a no-op on other platforms: where insets are genuinely reported — the
notch and home indicator on iPhone, the status and navigation bars on Android —
it removes those too. In a codebase shared with those platforms, install it on
tvOS only:

```dart
builder: (BuildContext context, Widget? child) => TvOSInfo.isTvOS
    ? TvOSRemoveTitleSafePadding(child: child!)
    : child!,
```

That conditional is safe because `TvOSInfo.isTvOS` is decided once for the
process. A condition that can change while the app runs does not belong in this
position: the two branches build different subtree roots, so flipping one would
unmount everything below.

## Flutter's focus under a screen reader

With VoiceOver or Switch Control running, the tvOS focus engine moves the cursor
to the widget it is reading — and Flutter's own focus does not follow. Select
arrives as a key, and a key activates whatever Flutter focused, so the viewer
hears one widget announced and activates another. Measured with VoiceOver on an
Apple TV 4K running tvOS 27.2.1: a swipe moved the cursor from the first button
to the third while Flutter's focus stayed on the first, and Select pressed the
first. Switch Control sets the same flag the engine gates on and is expected to
behave the same way; that has not been measured.

The engine answers by dispatching a focus action to the node that took native
focus, and the framework hands that action to whatever `onFocus` handler is on
that node. Flutter's own `Focus` widget installs one on every platform except
`TargetPlatform.iOS` — which is what tvOS reports itself as — so on this platform
the handler has to come from the app.

### In a widget you wrote: one parameter

Put `onFocus` on the `Semantics` the widget already has, beside its tap:

```dart
Semantics(
  container: true,
  button: true,
  label: title,
  onFocus: () => _node.requestFocus(),
  child: InkWell(focusNode: _node, onTap: open, child: artwork),
)
```

That is the whole fix for a widget you own. It adds no focus node, keeps every
inner semantics node, and the handler is already on the node the focus engine
names. A real app has a handful of focusable widget *classes*, not hundreds of
call sites, so this is a handful of edits.

### In a widget you cannot edit: the wrapper

For a Material button, a player control or a third-party widget, wrap it:

```dart
TvOSFollowFocusCursor(
  child: ElevatedButton(onPressed: play, child: const Text('Play')),
)
```

**Wrap a leaf.** The wrapper can only reach the child's semantics node by
merging the subtree into it, and a merge leaves one node with one tap where
there were two. A second control drawn on the same tile — a "Record" button, a
"More info" — stops being reachable with a screen reader on while staying
reachable with the arrow keys off, which is a control sighted viewers have and
blind viewers do not. A subtree containing a text field is worse: the field's
flag lands on the merged node, the engine never sends the focus action to a text
field, and focus silently stops following for the whole card. Use the recipe
above for anything composite.

Off tvOS, on an iPhone or iPad as well as on Android TV, the wrapper builds its
child alone and changes nothing, so a shared build pays none of this.

### What to know about both

**They cover one direction.** The cursor moves Flutter's focus. The other one is
the engine's: when Flutter's focus moves, it takes the cursor along, from a
widget of your app that the cursor is on. Where the cursor starts is up to tvOS,
after a cold start or when a dialog closes. Right after launch it can still be
behind Flutter's focus until the next key press.

**tvOS scrolls as well.** A swipe synthesises no arrow key while an assistive
technology runs, so it is tvOS and not Flutter's directional traversal that
brings an off-screen tile in. After an arrow key both scroll, and the row may not
come to rest where Flutter put it: the focused tile can be left partly cut off.
If you see that, scroll it in yourself when it takes focus, with
`Scrollable.ensureVisible` from `onFocusChange`, and jump rather than animate
while an assistive technology runs, so that two movements do not pull at one row.
Give each item a stable key, so that a rebuild does not destroy the node the
cursor is on.

**They need an engine that dispatches the action** — fluttertv engine 3.50.4 and
later. On an earlier one the handler is simply never called.

All of this disappears when the framework's iOS exclusion is lifted upstream
(flutter/flutter#150030 is the blocker its TODO names): a plain `Focus` will then
install the handler itself, inside the widget, with no merge and no wrapper.

## API Reference

| Property | Type | Description |
|----------|------|-------------|
| `TvOSInfo.isTvOS` | `bool` | Whether the app is running on tvOS |
| `TvOSInfo.tvOSVersion` | `String` | tvOS version (e.g., "18.4") |
| `TvOSInfo.deviceModel` | `String` | Device model name |
| `TvOSInfo.machineId` | `String` | Machine identifier (e.g., "AppleTV14,1") |
| `TvOSInfo.isSimulator` | `bool` | Running in tvOS Simulator |
| `TvOSInfo.supports4K` | `bool` | 4K output capability |
| `TvOSInfo.supportsHDR` | `bool` | HDR display support |
| `TvOSInfo.supportsMultiUser` | `bool` | Multi-user support (tvOS 14+) |
| `TvOSInfo.displayWidth` | `int` | Native display width in pixels |
| `TvOSInfo.displayHeight` | `int` | Native display height in pixels |
| `TvOSInfo.displayResolution` | `String` | Display resolution (e.g., "3840x2160") |

## Requirements

- Flutter 3.19.0+
- tvOS 15.0+ deployment target
- Built with [flutter-tvos](https://fluttertv.dev) CLI

## Multi-platform / monorepo usage

`flutter_tvos` is safe to add to a core package shared across tvOS, iOS,
Android, and Web. On Web, `dart:ffi` and `dart:io` are excluded at compile
time via conditional imports — no stub workarounds needed in your code.

All `TvOSInfo` properties return safe defaults on non-tvOS platforms:

| Platform | `isTvOS` | strings | ints |
|----------|----------|---------|------|
| tvOS | `true` | real values | real values |
| iOS / macOS | `false` | `''` | `0` |
| Android / Linux / Windows | `false` | `''` | `0` |
| **Web** | `false` | `''` | `0` |

`TvRemoteController.init()` is a no-op on all non-tvOS platforms.

## License

BSD 3-Clause. See [LICENSE](LICENSE) for details.

This project is not affiliated with or endorsed by Google or Apple.
Flutter is a trademark of Google. tvOS is a trademark of Apple Inc.

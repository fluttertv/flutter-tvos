## [Unreleased]

- New: a key now says where it came from. `TvRemoteController.sourceOf`
  answers `TvKeySource.swipe`, `click`, `press` or `media` for a key while it
  is held, which is what separates a swipe across the touch surface from a
  click near its edge — the two produce the same arrow key, and a screen that
  changes channel on an arrow would otherwise change channel when a thumb
  brushes the remote. Needs an engine that sends the announcements; on an
  older one every key answers `null`.
- New: `TvKeyFilter.ignoringSwipes` wraps a `Focus.onKeyEvent` handler so the
  arrows it should ignore never reach it. It adds no widget and no focus node,
  and does not consume what it filters — a filtered key still moves focus.
- New: `TvRemoteController.originOf` reports both where a key came from and
  whether a finger was on the remote's surface when it was made. The second
  answers what the source cannot: a press of the touch surface and a game
  controller's primary button arrive as the same key with the same source.
- New: `TvKeys` groups the keys the plugin sends by meaning — `directional`,
  `select`, `back`, `playToggle`, `transport`, `paging`. Membership is
  necessary and not sufficient: an arrow is directional whether it was swiped
  or clicked, so read it together with the source.
- Changed: `SwipeDirection` is now `TvDirection`. The old name still works as
  a deprecated alias, since a swiped arrow and a clicked arrow are the same
  value and naming the type after the swipe described only one of them.
- Fixed: a touch message with no readable position no longer reads as a finger
  at the centre of the pad. It used to default to `(0, 0)`, and the swipe
  detector turned that jump into a `SwipeEvent` an app would act on.
- Fixed: when the native `configure` handshake is never acknowledged, the
  error now names what actually breaks — the plugin's channel stays shut, so
  no touch events, no swipes and no key sources arrive at all — instead of
  reporting only that custom tuning was not applied. An app that reassigns
  `config` as it changes screen used to suppress the report entirely, because
  each superseded push gave up silently.
- Docs: the README's remote-control section now states what produces no key at
  all (a tap, an uncommitted swipe, a swipe while VoiceOver or Switch Control
  runs — the gate is on the touch path only, so the outer ring, Menu and the
  media commands still produce theirs), that a click biased off-centre
  arrives as `arrowLeft` or `arrowRight` and never as a vertical arrow, that
  a click reports its position as `0.0` rather than carrying none, and that a
  detach closes an open click bracket but ends no touch.
- Docs: the earlier entries above described a `press` source reaching the app
  from a hardware keyboard, and an actuation that followed from the source.
  Neither is what the plugin does; both are corrected in place. The field is
  now `TvKeyOrigin.touchInFlight`, which is what native measures.
- New: `TvRemoteController.addKeyReleaseListener` says when a key this plugin
  announced was released, and whether the viewer did it. It returns its own
  removal, and that is the removal to use: `removeKeyReleaseListener` matches
  by closure identity, so a lambda passed to one and a differently written
  lambda passed to the other leaks the first without a word. Gate a held action
  on this rather than on the raw `KeyUpEvent`: the view controller going away,
  assistive navigation taking the touch surface mid-drag, and UIKit cancelling
  the gesture — Siri, a system overlay, the screen saver, the gesture losing to
  another recognizer, or an embedded platform view taking the touch — all
  release every key still held, announced to Flutter exactly like a release the
  viewer made, so a hold-to-seek or a press-and-hold ring that completes on the
  up completes one nobody asked for. A reason this version cannot read, and an
  engine that sends none, both read as the viewer letting go — a hold that can
  never complete is worse than one that occasionally completes early. The fan
  out is process-wide and keyed on the logical key alone, so a screen covered
  by a pushed route still hears it; gate on the route, as the README recipe
  does. Backgrounding is the one cause on that list with a measurement behind
  it: with an arrow held, the tvOS 18.5 Simulator released it at
  `AppLifecycleState.inactive` — 7.2 seconds before the viewer let go, and a
  second before the app left the screen — carrying the plugin's reason and not
  the viewer's. A swipe-driven arrow takes a different path in the plugin and
  has not been measured.
- New: `TvKeyRelease.origin` carries the origin the hold began with, captured
  before the record is dropped. "Complete the hold only if it began as a
  deliberate click" needs the source and the release together, and by the time
  a listener runs `originOf` already answers `null`.
- New: `TvKeyRelease.wasUserRelease`, which is not the negation of
  `wasSynthetic`. There are three answers — the viewer did it, the plugin did
  it, nobody said — and writing the third by hand as `reasonName != 'user'`
  reads true on every engine older than the field, which makes the hold never
  complete.
- New: `announcesKeyActuation` and `announcesReleaseReason` alongside
  `announcesKeySources`, each with the same three states. A capability list is
  not all-or-nothing: an engine can ship one of these without the others, which
  is exactly why the README tells apps to read the feature names rather than
  compare the protocol version.
- New: `debugAnnounceKeyRelease` for tests — it drops the record *and* tells the
  release listeners, which is what the release path does.
  `debugForgetKeySource` only forgets, so a test driving it saw no
  `TvKeyRelease` at all; the README said otherwise.
- New: `TvRemoteController.capabilities` and `announcesKeySources` report what
  the engine underneath the app can do, as it answered the `configure`
  handshake. Without it a `null` from `sourceOf` cannot be told apart from an
  engine that never announces provenance, and an app shipping against a mixed
  engine fleet has to assume the worst for all of them. `announcesKeySources`
  has three states on purpose: `null` while the handshake has not landed,
  `false` for an engine that answered and announces nothing, `true` for one
  that does.
- Fixed: a key release listener that throws no longer stops the listeners
  registered after it from hearing the release. A synthetic release arrives
  exactly when a view is going away, which is when `setState` after `dispose`
  happens, so the throwing listener is the likely one — and it was taking the
  live screen's listener down with it.
- Fixed: a `TvKeyFilter.where` predicate that throws no longer stops directional
  focus traversal. Flutter's `FocusManager` calls `onKeyEvent` with no
  try/catch of its own, so the throw unwound past every ancestor `Focus` and
  `Shortcuts` node: focus stopped moving, and on a held arrow at the repeat
  interval the remote read as dead while the log filled. `origin!.source` on a
  key this plugin never announced was all it took. The key now falls through to
  the wrapped handler and the throw is reported.
- Fixed: an unreadable `protocol` version in the `configure` reply no longer
  discards the feature names beside it. An engine that visibly announces was
  being reported as announcing nothing, permanently and silently, which sent
  every app on it down the degraded path. `protocolVersion` is now nullable and
  the mismatch is reported.
- Fixed: a native side that registers its `configure` handler and then never
  answers is now caught. It consumed no retry budget and reached no report, so
  every capability getter answered `null` for the life of the process with
  nothing in the log.
- Fixed: a `down` field that is neither `true` nor `false` no longer fires the
  release listeners. `@(1)` instead of `@YES` on the native side is one
  character, and it sent every key *down* down the release branch — committing
  a hold at the instant it began.
- Fixed: `capabilities.features` is handed out unmodifiable. Mutable, an
  `add` made `announcesKeySources` answer `true` for a capability the engine
  never claimed, for the rest of the process.
- New: `TvKeyOrigin.sourceName` keeps what native called the source, verbatim,
  including a name this version has never heard of. `source` stays `null` for
  those, so nothing has to guess — but an app can now report which source a
  newer engine announced instead of only that it could not name it.
- Changed: the predicate `TvKeyFilter.where` takes now receives the `KeyEvent`
  as well as the origin. On this remote almost no useful filter can be written
  from the origin alone — a click near the edge of the pad arrives as a
  horizontal arrow and Select arrives as `enter` from both the pad and a game
  controller — so a screen that wants to ignore swipe-derived arrows while
  still accepting a swipe-derived Select has to know which key it is judging.
  `TvKeyFilter.ignoringSwipes` is unchanged.

## 1.2.0

- New: `TvOSRemoveTitleSafePadding` reports zero `MediaQuery` padding to its
  subtree, and `kTvOSTitleSafeInsets` exposes the insets UIKit reports on tvOS
  (80 horizontal, 60 vertical) so an app can apply them where it wants them.
  This is for the band that appears at the two ends of a `ListView` on tvOS and
  on no other platform: a `ScrollView` with a null `padding` consumes
  `MediaQuery.padding` along its main axis. The widget defers to
  `MediaQuery.removePadding`, so `viewPadding` is reduced by what was removed
  rather than zeroed, and `viewInsets` is untouched.
- It is not a no-op off tvOS: where insets are genuinely reported it removes
  those too. The README shows the `TvOSInfo.isTvOS` guard for a shared widget
  tree.
- No default changed: `MediaQuery.padding` still reports the title-safe insets
  as before.

## 1.1.5

- `tvos/Package.swift` declares tvOS 15.0, the floor the podspec and the
  README state and the flutter-tvos engine has required since flutter-tvos
  1.6.0. It still said tvOS 13. flutter-tvos builds this plugin through Swift
  Package Manager, so what 1.1.4 said about the deployment target held only
  for a CocoaPods build.
- An app whose Xcode project still declares a deployment target below 15.0
  should raise it to 15.0 (`TVOS_DEPLOYMENT_TARGET` and the `Podfile`
  platform line), or regenerate `tvos/` with `flutter-tvos create .`: Swift
  Package Manager does not let a package depend on one with a higher floor
  than its own.
- The podspec's `s.version` follows the package version again. It had stayed
  at 1.1.0.
- No library, API, or native code changes — `lib/` and `tvos/Classes/` are
  byte-identical to 1.1.4.

## 1.1.4

- Documentation: the README describes how the Menu button (Back on the
  second-generation Siri Remote) reaches Flutter with the tvOS engine in
  flutter-tvos releases after 1.12.1: a `LogicalKeyboardKey.goBack` key event
  first, then `popRoute` on release only if nothing handled the key. It shows
  how to handle Menu in Dart and what that means on an app's top-level screen.
  The behaviour comes from the engine, not from this package.
- Published for the first time with this version: the podspec's tvOS
  deployment target is 15.0 (was 13.0), and the README's requirements say so;
  the example app uses the UIScene lifecycle and takes Material from
  `package:material_ui`. These landed in the repository after 1.1.3.
- No library, API, or native plugin changes — `lib/` and `tvos/Classes/` are
  byte-identical to 1.1.3.

## 1.1.3

- Documentation: the README no longer says this package wires the Siri Remote to
  Flutter's focus system. The engine does that — an app using only `Focus`,
  `FocusTraversal`, `Shortcuts` and standard focusable widgets responds to the
  remote without depending on `flutter_tvos` at all. The README now says what the
  package is actually for (tuning key synthesis, the analog touch stream, swipe
  events) and calls out raw touch forwarding as the one feature that genuinely
  requires it.
- Example app: the tvOS Xcode project now derives bundle paths from
  `$(WRAPPER_NAME)` instead of `$(PRODUCT_NAME).app` (the latter is wrong
  whenever the product name is overridden), and gained a build phase that
  code-signs the `Flutter.framework` embedded through the Swift Package Manager
  umbrella — Xcode embeds it but does not sign it, so device installs otherwise
  carry nested code signed by a foreign team. These landed in the repository
  earlier but had never been published, because the package version was not
  bumped at the time.
- No library, API, or native plugin changes — `lib/` and `tvos/Classes/` are
  byte-identical to 1.1.2.

## 1.1.2

- Documentation: list Siri Remote support in the README feature summary and
  bump the install snippet to the current version. No functional or API
  changes.

## 1.1.1

- Fixed the remote-control `configure` handshake racing native plugin
  registration at startup. `TvRemoteController.init()` now retries the
  `configure` call until the native `FlutterTvRemotePlugin` acknowledges it,
  so the touchpad reliably starts forwarding swipe/touch events instead of
  intermittently appearing dead when the first push landed before the native
  handler was registered. The retry now only swallows the expected
  `MissingPluginException` / `PlatformException` (any other error — e.g. a
  config serialization bug — propagates instead of being silently retried),
  and if the handshake is never acknowledged within the retry budget it
  surfaces via `FlutterError.reportError` rather than giving up silently.

## 1.1.0

- Added Swift Package Manager support. `flutter_tvos` now ships a
  `tvos/Package.swift` alongside its podspec, so apps using SPM-based plugin
  integration link it through the generated `FlutterGeneratedPluginSwiftPackage`
  umbrella. Previously this FFI plugin was CocoaPods-only because its symbols,
  resolved at runtime via `dart:ffi`, had no compile-time caller and the static
  linker dropped them. The plugin now declares its exported C symbols under
  `flutter.plugin.platforms.tvos.ffiSymbols`; flutter-tvos reads that list to
  emit forced link references in the app's generated registrant, and each export
  is annotated `__attribute__((used))` / `visibility("default")` so it reaches
  the binary's dynamic symbol table. Requires flutter-tvos 1.3.0 or newer; older
  CLIs ignore `ffiSymbols` and the plugin continues to work via CocoaPods.

## 1.0.5

- Updated compatibility with Flutter 3.44.0.

## 1.0.4

- Fixed `dart:ffi` and `dart:io` compile errors on Web. `flutter_tvos` can now
  be added to a core package shared across tvOS, iOS, Android, and Web targets
  without stub workarounds. All `TvOSInfo` properties return safe defaults
  (`false` / `''` / `0`) on Web.

## 1.0.3

- Example: call `WidgetsFlutterBinding.ensureInitialized()` before `TvRemoteController.instance.init()` so the Flutter binding is ready when the platform channel attaches.
- pubspec: added `issue_tracker` link so GitHub issues surface on pub.dev.

## 1.0.2

- Removed the `runTvApp` helper from the public API; apps should use normal `runApp`.
- `TvRemoteController.instance.init()` now attaches Dart touch handlers explicitly and remains a no-op off tvOS.
- Updated README setup/tuning guidance to reflect explicit initialization and current usage patterns.

## 1.0.1

- Changelog corrected and metadata updated for publication on pub.dev (removed incorrect 1.1.0 header and merged entries under 1.0.0).

## 1.0.0

### Remote Control (RCU)

- `TvRemoteController.init()` — Siri Remote wired to
  Flutter's keyboard/focus pipeline on tvOS; passthrough on iOS/Android.
- `TvRemoteConfig` — runtime-tunable thresholds (swipe, D-pad dead
  zone, auto-repeat delays); shipped to native via method channel.
- `TvRemoteController.addRawListener` — raw touchpad events for
  custom swipe zones (video scrubbers etc.).
- `TvRemoteController.addSwipeListener` — receive aggregated
  `SwipeEvent` notifications (direction + magnitude + isFast) without
  hand-rolling a `SwipeDetector` from raw touches. Raw and swipe
  listeners fire in parallel for the same gesture.
- Lock-screen media commands (`MPRemoteCommandCenter`) forwarded to
  `flutter/keyevent` so widgets reacting to
  `LogicalKeyboardKey.mediaPlay/Pause/Stop/...` light up for free.

### Round-3 review follow-ups (Flutter Android / flutter-tizen parity)

- **Select → `LogicalKeyboardKey.enter`** (was `select`). Flutter's
  default `ActivateIntent` binds to `enter`, so standard buttons and
  list items now activate on Select press without any app-level
  shortcut registration.
- **Menu → `Navigator.maybePop`** via `flutter/navigation popRoute`
  (was a dead `press(key=menu)` method call). Mirrors Android's
  physical back-button behavior.
- **Play/Pause → `LogicalKeyboardKey.mediaPlayPause`** (was a dead
  `press(key=playPause)` method call). Via Android keymap (Flutter's
  macOS map has no media entries).
- **Touches channel no longer spams** "message discarded" warnings
  when no `addRawListener` is registered — engine installs a no-op
  drain, transparently replaced by Dart handler on attach.

- Initial release
- Platform detection: `isTvOS`, `isSimulator`
- Device info: `tvOSVersion`, `deviceModel`, `machineId`
- Capability queries: `supports4K`, `supportsHDR`, `supportsMultiUser`
- Display info: `displayResolution`
- Result caching with `clearCache()` support

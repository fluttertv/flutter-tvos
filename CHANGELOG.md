# Changelog

All notable changes to flutter-tvos will be documented here.

## [1.14.0] - 2026-12-24

### Added

- `--disable-service-origin-check` reaches the app on a physical Apple TV, for a
  debugger that has to connect to the TV's own address, such as one on another
  computer. The tool prints that address. `flutter-tvos run` itself does not need
  the option, see *Fixed*
  ([#115](https://github.com/fluttertv/flutter-tvos/pull/115)).

### Changed

- **Upgraded to Flutter 3.50.4** (`fd84ba6db81a704a5cc59ea539c3ecc244c930b3`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-7a904a4ec96359e054640263ed226dae1ad46ab5`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-7a904a4ec96359e054640263ed226dae1ad46ab5).
- **The Dart VM Service on a physical Apple TV asks for its token again.** The
  tool used to switch the token off, and the service of a debug or profile build
  listens on the local network, so anyone on it could take control of the app. The
  address the tool prints now carries the token, as it does for a simulator.
  `--disable-service-auth-codes` still switches it off
  ([#118](https://github.com/fluttertv/flutter-tvos/pull/118)).
- **VoiceOver and Flutter's focus stay together.** When Flutter's focus moves,
  the tvOS focus and the VoiceOver cursor move with it, so Select activates the
  widget the cursor is on, and a row can be walked past its visible edge. Two
  cases are still open: an arrow held right after launch, and a swipe that ends on
  a text field. For swipes to move Flutter's focus as well, use
  `TvOSFollowFocusCursor` from `flutter_tvos` 1.2.0 or `onFocus`; that package's
  README says when to use which, and what to do when a focused item is left partly
  cut off.
- While VoiceOver or Switch Control runs, a click near the edge of the clickpad is
  a Select, not an arrow.
- The engine reports whether a remote key came from a swipe, a click, a press or a
  media button, for `TvRemoteController.sourceOf` in `flutter_tvos` 1.2.0.

### Fixed

- **`flutter-tvos run --debug` connects to a physical Apple TV.** The app
  started, but the Dart VM Service refused the tool with a 403, because it does
  not accept a request addressed to the Apple TV's network address. The tool now
  relays a port on the Mac to it and connects there, so hot reload and hot
  restart work without a flag, and the service's own checks stay on. When the
  Apple TV cannot be reached, the tool says so instead of only trying again
  ([#118](https://github.com/fluttertv/flutter-tvos/pull/118)).
- **`flutter-tvos attach` reaches an app on a physical Apple TV.** It got the same
  403 when it was given the app's address on the network, and never found the app
  when it was given none. It now looks for the app on the network, and connects
  through a relayed port as `run` does
  ([#118](https://github.com/fluttertv/flutter-tvos/pull/118)).
- The warnings about debugger support for the Apple TV also name the command that
  prepares it (Xcode 16.3 and later), for when the Devices window does not start it.
- The guides cover debugging on a physical Apple TV and name the right keys while
  an app runs: `v` opens DevTools, `d` detaches.

## [1.13.2] - 2026-12-10

### Changed

- **Upgraded to Flutter 3.50.2** (`7ba05ddf9b7af365a5d690bd7c42718d74a17a75`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-8371b26d4892086c0a603af1516deb430b197660`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-8371b26d4892086c0a603af1516deb430b197660).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.13.1] - 2026-12-05

### Changed

- **Upgraded to Flutter 3.50.2** (`7ba05ddf9b7af365a5d690bd7c42718d74a17a75`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-bd1d1028bd92bca9d71a2fe7f03a61b65237f9f3`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-bd1d1028bd92bca9d71a2fe7f03a61b65237f9f3).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.13.0] - 2026-11-24

### Added

- **Code assets from Dart build hooks are installed into tvOS apps** (#95).
  A package that ships a native library through `hook/build.dart` and calls
  it with `@Native` now works on tvOS: each dynamic library is bundled as
  `<name>.framework` in the app's `Frameworks/`, install-named
  `@rpath/<name>.framework/<name>`, stripped with a dSYM outside debug, and
  listed in `NativeAssetsManifest.json`, as Flutter does for iOS. Until now
  the hooks ran and their code assets were discarded.

  Still behind `flutter config --enable-dart-data-assets`, like the hook pass
  itself: turning it on by default would start running every hook in every
  tvOS app on upgrade. Only the pass that told the hooks `tvos` contributes;
  the libraries of the iOS-family retry are iPhone libraries and stay
  discarded.

  The manifest key is `ios_arm64`, not `tvos_arm64`. The tvOS engine is the
  iOS engine, and it picks the key at compile time from `FML_OS_IOS`, which
  is set on tvOS too. An app whose manifest says `tvos_arm64` fails its first
  `@Native` call with "No asset with id ... found"; checked on a simulator.

  **A hook still cannot tell device from simulator** (see 1.8.0), and for a
  native library that decides whether it loads at all. So the build reads the
  Mach-O platform of every library before installing it, and fails, naming
  the library, when it was built for the other SDK, instead of shipping an
  app that fails at launch. A device and a simulator build share one hooks
  cache entry, so a package has to choose the SDK by some means of its own,
  such as a user-define in the app's `pubspec.yaml`. `native_toolchain_c`
  cannot build for tvOS; see `doc/develop-plugin.md`.

  Native assets have to stay enabled too (they are by default); with them
  off, or when a hook only builds through the iOS-family retry, the build warns
  that code assets were discarded. Turning either flag on or off takes effect
  on the next build, without `flutter-tvos clean`, and a library the app no
  longer has is removed from it.

  The "Embed Flutter.framework" build phase embeds and signs the libraries,
  which also covers archiving from Xcode. A project created with 1.9.0
  through 1.12.2 whose phase is unchanged has the phase updated in
  `tvos/Runner.xcodeproj/project.pbxproj` on its next build, and the build
  says so. A phase that was edited is left alone. Whether a project embeds
  the libraries is not judged from its project file, since an XML-format
  project file, a script kept in a file or another phase can do it: the
  libraries an earlier build left in the app are removed before Xcode runs,
  and the built app then shows which ones the Xcode build embedded.
  Simulator and `--no-codesign` builds add the missing ones after the Xcode
  build, with a warning, and a signed device build stops after the Xcode
  build, printing the lines to add, instead of adding them to an app Xcode
  has signed, which would break its signature.

  Each library's framework declares tvOS in its `Info.plist`
  (`CFBundleSupportedPlatforms`, `DTPlatformName`, `UIDeviceFamily`), takes
  `MinimumOSVersion` from the library, with a warning when that is above the
  app's deployment target, and a library that would be named
  `Flutter.framework` or `App.framework` stops the build.

### Fixed

- **tvOS plugins are found from what `pub get` resolved**, the package
  config and package graph in `.dart_tool/`, the way Flutter finds its own
  plugins ([#99](https://github.com/fluttertv/flutter-tvos/issues/99)). They
  used to be read from the `dependencyGraph` of
  `.flutter-plugins-dependencies`, which Flutter keeps only for backwards
  compatibility; without it, or with it in another shape, an app was built
  with no plugins and every plugin call threw `MissingPluginException` at
  runtime, with no error at build time. The plugins found, and their order in
  the registrants, the Podfile list and the Swift package, are the same as
  before, and a tvOS plugin that is only a dev dependency is still included. A
  package config or package graph that is still missing or unreadable after
  `pub get` now stops the build and says to run `flutter-tvos pub get`.

- `flutter-tvos daemon`, `run --machine` and `attach --machine` work again
  ([#100](https://github.com/fluttertv/flutter-tvos/issues/100)). All three
  stopped before doing anything, with a `StateError` or `TypeError` about the
  logger, because flutter-tvos always built a plain terminal logger, and these
  commands need the daemon and machine-output loggers stock Flutter builds for
  them. This also kept IDEs, which drive the tool through the daemon and
  `--machine`, from running or attaching to an app. The logger is now built by
  Flutter's own logger factory, from the same flags stock reads
  (`--machine`, `--verbose`, `--prefixed-errors`, the command name), with the
  `(tv)` device category rewrite kept in the chain; it never touches a line of
  JSON output.

  The 1.12.0 entry saying the daemon reports `"cpuArch": "arm64"` for tvOS
  devices did not hold as released: the daemon failed at startup. `devices
  --machine` did report it. With this fix the daemon starts, and its device
  list carries the same `cpuArch` field.

- The launcher prints its own messages ("Running pub get...", pub's output,
  "Compiling flutter-tvos...", the Flutter SDK setup lines) to stderr, as
  stock Flutter does. They went to stdout, so the first `--machine` or
  `daemon` command after an edit or an upgrade began with lines that are not
  JSON.

- **`flutter-tvos precache --force` keeps the tvOS engine stamp it writes**
  ([#101](https://github.com/fluttertv/flutter-tvos/issues/101)). It cleared the
  cache stamps after downloading the tvOS engine, which deleted the engine's
  fresh stamp, so the next command found the engine stale and downloaded all of
  it again. It now takes the cache lock and clears the stamps before it
  downloads anything, as stock `flutter precache` does, so the tvOS engine is
  also no longer downloaded without holding the cache lock.

- **A build hook's discarded iPhone library no longer fails a tvOS build**
  ([#102](https://github.com/fluttertv/flutter-tvos/issues/102)). When a
  package's hook cannot be told `tvos` — one on `package:code_assets` 1.x
  throws on it — the hooks run again as the iOS family, so that the package's
  data assets are still collected; the code assets that pass produces are
  discarded. From 1.12.0 that second pass checked those code assets anyway, and
  `package:code_assets` 2.x, which 1.12.0 moved to, reads an iOS library's
  header: a universal `arm64` + `x86_64` library (what cargokit-style hooks
  ship), an `arm64e` one, or one built for another architecture failed the
  build with "A Dart build hook failed while building for tvOS, both as tvOS
  and as the iOS family", where 1.11.5 built the same app. Only 1.12.0
  through 1.12.2 are affected, and only with Dart data assets enabled.

  The second pass now skips the checks on the code assets it discards — the
  same ones the first pass has always skipped — and keeps the rest: data
  assets are checked as before, a hook that fails or writes a code asset that
  cannot be read still fails the build, and a library the hook reports still
  makes the hook run again when it changes.

## [1.12.2] - 2026-11-21

### Changed

- **Upgraded to Flutter 3.50.1** (`ae9b586f34a8443573f82ef57c3bf914a908cbf7`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-1fb4730463bc3c1096c7f0cd4e131ff839e5c66c`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-1fb4730463bc3c1096c7f0cd4e131ff839e5c66c).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

- **Menu (Back on the second-generation Siri Remote) reaches Flutter as a
  key event first.** The engine sends `LogicalKeyboardKey.goBack` down and up
  on `flutter/keyevent`, the logical key Flutter reports for Android's Back
  key. It sends `popRoute` on `flutter/navigation` only when the button is
  released, and only if nothing reported the key down or the key up as
  handled. Up to 1.12.1, Menu sent only `popRoute`, when the button went down,
  and no key event.

  For existing apps:
  - Routes, dialogs and `PopScope` now pop when Menu is released, not when
    it goes down.
  - An app that already listens for `goBack`, for example for Android TV,
    now receives it on tvOS. If it reports the key as handled, nothing pops.
  - An app that handles `goBack` on its top-level screen keeps the app open:
    Menu leaves for the Home screen only when nothing handles it.

  Flutter binds nothing to `goBack` by default, so an app that does not
  handle it pops as before, on release. The change is in the engine and comes
  with the engine artifacts of this release. The `flutter_tvos` package README
  describes the new behaviour and how to handle Menu.

## [1.12.1] - 2026-11-20

### Changed

- **Upgraded to Flutter 3.50.1** (`ae9b586f34a8443573f82ef57c3bf914a908cbf7`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-7997cf369898d2b11ddc32f9353d91f5c3313fa8`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-7997cf369898d2b11ddc32f9353d91f5c3313fa8).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.12.0] - 2026-11-14

### Changed

- **Upgraded to Flutter 3.50.0** (`ab2912035e160d9cad6306df307576da6128ebdb`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-ae4811426a243ec8d3591a1c34a4ffaa3f7d7f92`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-ae4811426a243ec8d3591a1c34a4ffaa3f7d7f92).
  Stock commands keep their new 3.50 options and behaviour, among them
  `clean --include-xcode-workspace` (plain `clean` no longer runs
  `xcodebuild clean`), `test --preset`, and
  `logs`/`run`/`drive`/`attach --adb-log-filtering`.

  A Flutter minor, so the CLI was ported by hand rather than by the release
  train: it analyzes and tests clean against the new SDK, and an app created
  from the template, on the published artifacts, draws and hot reloads and
  restarts on a tvOS simulator, and its device release build compiles unsigned.
- `flutter-tvos precache --host-arch` picks the architecture of the stock
  Flutter host artifacts, as in Flutter 3.50. The tvOS engine artifacts have no
  per-architecture variants, so it does not change what the tvOS step
  downloads, and it now says so with a warning.
- `flutter-tvos create --platforms=tvos` and the example app `plugin port`
  writes now take Material from `package:material_ui`, as Flutter 3.50's own
  app template does (`package:flutter/material.dart` is deprecated in 3.50).
- `flutter-tvos devices --machine` and the daemon report `"cpuArch": "arm64"`
  for Apple TVs and tvOS simulators, as Flutter 3.50 does for every device.
- A build hook that reads its target OS through `package:code_assets` 2.x now
  sees tvOS as a named OS (`OS.fromString('tvos')`); the wire value is
  unchanged.

## [1.11.5] - 2026-10-30

### Changed

- **Upgraded to Flutter 3.47.9** (`c197ca5199e9ee5661e865596c9c07294dfab51c`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-c3a30f612b02e477b990b54706c09a4efcdd1f62`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-c3a30f612b02e477b990b54706c09a4efcdd1f62).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.11.4] - 2026-10-24

### Changed

- **Upgraded to Flutter 3.47.8** (`737ba8f885dc774b53b442759999a312c9461e4e`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-0d8abe14b789c9cd3dcc875927529dbf65f810ce`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-0d8abe14b789c9cd3dcc875927529dbf65f810ce).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.11.3] - 2026-10-13

### Changed

- **Engine artifacts rebuilt** with the two fixes below and published as
  [`engine-b118f6897f8f3427d1390c80bbefa90ee948c97e`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-b118f6897f8f3427d1390c80bbefa90ee948c97e).
  Flutter is unchanged at 3.47.7.

  Released by the release train: the tvOS engine unit tests passed, the CLI
  analyzes and tests clean, and the end-to-end matrix ran on a tvOS simulator
  with the device profile and release builds compiled.

### Fixed

- **A key held on a keyboard now comes up when the control it was pressed on
  leaves the screen.** If the key down opened a dialog or a route, or moved
  focus in a way that removed the focused control, the key's release never
  arrived. Select stayed down: the next Select was swallowed, and the first
  one's key up only arrived when that next one was released
  ([#92](https://github.com/fluttertv/flutter-tvos/issues/92)). An arrow
  repeated until another key was pressed. It took a keyboard and semantics
  turned on, which they always are in the simulator; on a device, that means
  VoiceOver, Switch Control or Speak Screen, or an app that turns semantics on
  itself. The Siri Remote was not affected.

- **A held arrow or page key stops repeating once its press has ended**, even
  when the end-of-press callback never arrives. A missed callback used to leave
  the key repeating every 80 ms until another key was pressed
  ([#91](https://github.com/fluttertv/flutter-tvos/issues/91)).

## [1.11.2] - 2026-10-09

### Changed

- **Upgraded to Flutter 3.47.7** (`abaf9c523780a608bd46686fd5e53740a07077f8`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-817dc7cce1947a12f601d7e06e85d625d5268367`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-817dc7cce1947a12f601d7e06e85d625d5268367).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.11.1] - 2026-10-02

### Changed

- **Upgraded to Flutter 3.47.6** (`5fc346839b5d0eef006ed8404392afb4dfae428d`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-af54f5d5df1db48b375dfd24327ee17fde88dfdb`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-af54f5d5df1db48b375dfd24327ee17fde88dfdb).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.11.0] - 2026-09-23

### Changed

- **New projects use the UIScene lifecycle**, as Flutter's iOS template does:
  `AppDelegate` adopts `FlutterImplicitEngineDelegate` and registers plugins in
  `didInitializeImplicitFlutterEngine`, a `SceneDelegate.swift` is added, and
  `Info.plist` declares the scene manifest. See
  [Flutter's migration guide](https://flutter.dev/to/uiscene-migration).

  This is required to run on tvOS 27 with Xcode 27. An app built with Xcode 27
  that does not use scenes does not launch on tvOS 27: tvOS stops it with
  *"UIScene life cycle is required for apps built with this SDK"*. tvOS 26 and
  earlier still run it, and by that message the requirement applies to apps
  built with the tvOS 27 SDK.

- **Existing projects are moved onto it when they build**, if their
  `AppDelegate.swift` is the one flutter-tvos generated, unchanged — the same
  rule Flutter applies to an unchanged iOS app — and their `Main.storyboard`
  still opens on `FlutterViewController`. Any other project is left alone, and
  the build says why and that the app will not launch on tvOS 27 until it is
  migrated by hand. A project already on scenes with that unchanged
  `AppDelegate` has it replaced too. A file the build cannot write is reported
  rather than failing it. With Flutter's `enable-uiscene-migration` setting off,
  nothing is edited.

- **A project on scenes no longer builds on the 3.32.8 line.** Its
  `AppDelegate` uses `FlutterImplicitEngineDelegate` and its scene
  `FlutterSceneDelegate`, which the 3.32.8 engine does not have. That covers
  new projects and ones this release migrates, so going back with
  `flutter-tvos use 3.32.8` needs the old `AppDelegate` and `Info.plist`, and,
  in a project this release created, `SceneDelegate.swift` taken out of the
  Runner target.

### Fixed

- **A project moved to the UIScene lifecycle starts its Flutter view**
  ([#87](https://github.com/fluttertv/flutter-tvos/issues/87)). The runner's
  `Main.storyboard` named `FlutterViewController` as a Swift class in the
  `Flutter` module, which UIKit cannot find, so it put a plain view controller
  there. Nothing noticed while `AppDelegate` built the window in code; with
  scenes the storyboard is the only source of the window, and the app started
  with no engine, no Dart output and no VM service. The template's storyboard is
  fixed, and a project already on scenes has the storyboards its scene manifest
  names fixed when it builds. With `enable-uiscene-migration` off, the build
  says what to fix instead.

- **Plugins work in a project created with `--platforms=tvos`.** Flutter 3.47
  stopped writing `.flutter-plugins-dependencies` for a project with none of its
  own platforms, and flutter-tvos finds tvOS plugins through that file. From
  1.6.0 (Flutter 3.47.0) on, in a tvOS-only project every native plugin threw
  `MissingPluginException`, no Dart plugin registered, and every FFI plugin's
  symbols were left out of the binary. flutter-tvos now writes the file itself
  when Flutter will not, after `pub get` and before the build.

- **A plugin package's own directory is left alone.** Run in a plugin's root,
  `flutter-tvos test` and the other commands that prepare tvOS tooling wrote
  `tvos/Flutter/GeneratedPluginRegistrant.swift`, `.flutter-plugins` and
  `.flutter-plugins-dependencies` into the plugin's source tree, as if it were
  an app. They belong to the app that uses the plugin, such as its example, and
  flutter-tvos now skips a plugin package the way Flutter does.

## [1.10.4] - 2026-09-20

### Changed

- **Upgraded to Flutter 3.47.5** (`6a19cca56475dbfba1478ee68d7bd0c2ef891da1`) and to
  engine artifacts
  [`engine-e149d9fdc27ee15f0ebec71bc65ec278d5a1417c`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-e149d9fdc27ee15f0ebec71bc65ec278d5a1417c).

  Ported by hand, not by the release train. 3.47.5 added a required
  `deviceVersion` to `LLDB`, so the CLI did not compile against it.

- **lldb is told which tvOS version it is attached to.** 3.47.5 takes the
  device's version and, from 27 on, sets the JIT breakpoint without
  `auto-continue` and drives lldb's stops by hand. flutter-tvos now reports the
  version devicectl gives it, where before the parameter did not exist.

  On an Apple TV this does not change the JIT: upstream's breakpoint never
  fires on this engine, which maps JIT pages RWX up front. What it changes is
  crash handling, which moves from an lldb stop hook into the tool's own log
  parsing. Nothing here runs tvOS 27 yet, so that path is unverified — see
  [#84](https://github.com/fluttertv/flutter-tvos/issues/84) — and reporting
  the real version is what upstream expects and what will be right when tvOS
  takes it. A device that reports a build number and no version now yields no
  version at all, rather than reading `23L773` as tvOS 23.

### Fixed

- **Instanced drawing no longer aborts the app on an Apple TV HD.** Every
  `flutter_gpu` draw with an instance count went through Metal calls that need
  an A9 or later; the Apple TV HD is an A8, so the first instanced draw raised
  an exception and the app died. That covers every `flutter_scene` app, and
  App Review tests on an Apple TV HD. The engine now uses the plain instanced
  calls, which every GPU family supports, whenever no base vertex or base
  instance is set — which is every draw Dart can issue. Apps already shipping
  need a rebuild against this release.

- **The engine artifacts carry the right licence.** The four tvOS zips shipped
  a C++ header comment naming Chromium, and the two host zips shipped nothing.
  All six now carry Flutter's `LICENSE` and the `THIRD_PARTY_LICENSES` aggregate
  that names Chromium, Skia, ICU and the rest, as BSD-3 clause 2 requires of a
  binary redistribution.

## [1.10.3] - 2026-09-14

### Changed

- **GitHub releases now carry their changelog entry.** The release page used to say
  "See CHANGELOG.md"; it now shows this file's entry for the released version,
  with the Flutter and CLI versions underneath.

- **Upgraded to Flutter 3.47.4** (`9584c6713b324636289d067944a46fd6b49df14b`).
  The engine artifacts are unchanged: 3.47.4 changed only `flutter_tools`, so
  `engine-87021d7a8cd67447b3e722a510bca8199d49f783` still describes them.

  Ported by hand, not by the release train. 3.47.4 cherry-picked
  [flutter/flutter#192301](https://github.com/flutter/flutter/pull/192301), which
  made `LLDB.attachAndStart` take a required `IOSDeviceSupport`, so the CLI did
  not compile against it. Verified with the full end-to-end matrix: debug on a
  tvOS simulator, and debug, profile and release on an Apple TV 4K (tvOS 26.6,
  Xcode 26.6), with hot reload and hot restart on the device.

- **The lldb attach on an Apple TV follows 3.47.4, except for the symbol path.**
  3.47.4 sends lldb `platform status` on every attach and prints a new message
  when the attach passes one minute; both apply to an Apple TV. It also sends
  `platform select remote-ios --sysroot <symbols>` when it finds iOS Device
  Support symbols. flutter-tvos never sends that for an Apple TV, so lldb keeps
  finding the tvOS symbols on its own, as it did on 3.47.3.

### Added

- **Messages that name the tvOS cause when a device debug attach is slow.**
  3.47.4 looks for symbols only in `iOS DeviceSupport`, and when the attach
  passes one minute with nothing to report it asks you to file a Flutter bug.
  On an Apple TV the message now says which of these it is:
  - Xcode has not prepared, or not finished preparing, debugger support for the
    Apple TV, naming the directory it is expected in
    (`~/Library/Developer/Xcode/tvOS DeviceSupport/AppleTV14,1 26.6 (23L773)`,
    from the model, OS version and build devicectl reports). `.finalized` marks
    a finished copy, since the lock files survive a successful one.
  - Debugger support is in place, so the delay is most likely the wireless
    connection, with how to restart the Apple TV or raise
    `FLUTTER_TVOS_LLDB_ATTACH_TIMEOUT_SECONDS`, or, if it is slow every time, a
    stale copy, with the command to remove it.

  When lldb reports during a debug session that it is reading system libraries
  from the Apple TV (`libobjc.A.dylib is being read from process memory`), that
  now reaches you as a warning too, instead of only the verbose log: a missing
  copy, or a prepared copy that is probably stale, with the command to remove
  it.

## [1.10.2] - 2026-09-10

### Changed

- **Upgraded to Flutter 3.47.3** (`e8113bf45620cbeb8aff64947ee4c93e16adb4cf`).
  Engine artifacts rebuilt from the ported patch set and published as
  [`engine-87021d7a8cd67447b3e722a510bca8199d49f783`](https://github.com/fluttertv/engine-artifacts/releases/tag/engine-87021d7a8cd67447b3e722a510bca8199d49f783).

  Ported automatically by the release train: the patch set applied and the tvOS
  engine unit tests passed, the CLI analyzes and tests clean against the new
  SDK, and the end-to-end matrix ran on a tvOS simulator with the device
  profile and release builds compiled.

## [1.10.1] - 2026-09-08

### Added

- **`flutter-tvos build tvos --no-codesign`**, mirroring `flutter build ios`.
  A device build always tried to sign: with no `DEVELOPMENT_TEAM`, no team in
  the Xcode project and no certificate in the keychain, `xcodebuild` failed with
  *Signing for "Runner" requires a development team*. There was no way to
  compile a device build on a machine without a certificate.

  That is what a CI compile check needs — it proves the app links and that the
  symbols it depends on reached the binary, both of which happen before signing.
  The flag also drops `-allowProvisioningUpdates` and the App Store Connect key,
  since an unsigned build has no profile to fetch.

  Verified on an `appletvos` release build with no team in the environment: the
  bundle comes out unsigned with no embedded provisioning profile, and all ten
  of `package:flutter_tvos`'s FFI symbols are defined and in the dyld export
  trie. Signed builds are unchanged.

## [1.10.0] - 2026-09-03

### Fixed

- **The engine is now signed with your `Apple Distribution` certificate**,
  instead of `Developer ID Application`. 1.9.0 stopped publishing origin-signed
  artifacts and signs the engine locally instead, but it would only sign with a
  Developer ID — a certificate only a team's Account Holder can create, subject
  to a per-team cap, and one a tvOS developer has no other reason to hold. A
  developer without one got a warning on an otherwise successful build and an
  unsigned engine in the bundle, then ITMS-91065 at submission. That is a
  regression against 1.4.0-1.8.0, where the published artifact carried a
  signature and nothing was required of the developer.

  `Apple Distribution` is the certificate every developer who can upload to
  TestFlight already has, so signing now asks nothing extra of anyone. Verified
  end to end against Apple: a tvOS build whose engine was signed
  `Apple Distribution` before embedding processed to `VALID` and cleared
  external testing, where the same build with an unsigned engine is rejected.

  `Developer ID Application` also satisfies the check and is what flutter.dev
  signs its own engine with, but it is no longer used: nobody shipping a tvOS
  app needs one, so accepting it would only add a branch that almost never
  fires. A development certificate is refused, as it is not known to satisfy
  the check.

  No action is needed on an existing project — signing happens in the artifact
  cache on every device build, so upgrading the CLI is enough.

### Added

- **`xcodebuild` can authenticate with an App Store Connect API key.**
  `-allowProvisioningUpdates` lets Xcode create or refresh a provisioning
  profile, but on its own it can only do so through a signed-in Xcode account.
  On a machine without a usable one — CI, or a developer who only has an API
  key — xcodebuild cannot fetch the profile and quietly settles for a cached
  wildcard instead.

  Any app with an entitlement then fails, and fails misleadingly:

  ```
  error: Provisioning profile "tvOS Team Provisioning Profile: *"
  doesn't include the Game Center capability.
  ```

  That names the capability the *wildcard* lacks, not the credential that is
  actually missing, so the obvious next step is to go auditing the App ID's
  capabilities in the developer portal — where everything is already correct.

  Set all three and the key is forwarded:

  ```sh
  export APP_STORE_CONNECT_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXX.p8
  export APP_STORE_CONNECT_KEY_ID=XXXXXXXXXX
  export APP_STORE_CONNECT_ISSUER_ID=<issuer-uuid>
  ```

  Values are trimmed, and a leading `~` is expanded against `HOME` — an
  interactive shell expands one before the CLI ever sees it, but a CI `env:`
  block, a quoted assignment, a `.env` file and an Xcode scheme variable all
  deliver it literally.

  Absent entirely, nothing is added and a machine with a working Xcode account
  behaves exactly as before, silently. Anything *between* that and a working
  setup is reported: a partly-set trio, a value that is empty rather than
  absent (which is how an undefined CI secret arrives), or a key path that
  does not exist. Staying quiet in those cases is indistinguishable from never
  having configured it, and the build goes on to fail with the capability
  message above, minutes later and nowhere near the cause. A successful
  handover names the key id at default verbosity, so "working" and
  "half-configured" can be told apart from the log.

  The `.p8` contents never pass through the CLI — only the path is read, and
  xcodebuild opens the file itself. The path, key id and issuer id are not
  secret and do appear in output, both on that success line and in
  xcodebuild's own echoed command line, which is dumped on a failed build.

  How it was established: an Apple TV device build of an app carrying
  `com.apple.developer.game-center` failed with the message above. The App ID
  was `UNIVERSAL` and already had `GAME_CENTER` enabled; querying the App Store
  Connect API showed the real gap was that no `TVOS_APP_DEVELOPMENT` profile
  existed for that bundle at all — iOS, App Store, watch and Mac profiles were
  all present. With the key forwarded, xcodebuild created the missing profile
  and the same build signed, installed and launched on the device unchanged.

### Changed

- `CONTRIBUTING.md` now warns that the compiled CLI snapshot is only
  invalidated by a change in git revision, so an edit under `lib/` does
  nothing until `bin/cache/flutter-tvos.snapshot` is removed. Detecting this
  in the tool was measured and rejected: it costs ~28ms of `git status` on
  every invocation, paid by every user to help only the few editing the CLI.

## [1.9.0] - 2026-08-29

### Added

- **The CLI signs the Flutter engine with your own Developer ID, automatically.**
  Apple's ITMS-91065 check requires the engine to carry a
  `Developer ID Application` signature *before* the build embeds it — signing the
  copy inside the app is not enough, and neither is the Distribution signature
  `xcodebuild -exportArchive` applies. Published artifacts stay unsigned, so the
  project carries no maintainer identity and cutting a release no longer depends
  on one person's certificate; instead every device build signs the engine
  locally from your keychain.

  Nothing to configure if you have a `Developer ID Application` certificate. If
  you do not, the build still succeeds and warns that a submission made from it
  will be rejected. `TVOS_ENGINE_SIGNING_IDENTITY` picks a specific identity
  (hash or name); `TVOS_ENGINE_SKIP_SIGNING=1` turns it off.

  Note that Apple lets only a team's **Account Holder** create a Developer ID
  certificate, with a per-team limit — an Admin on someone else's team will need
  the Account Holder to make one.

  How it was established: on one afternoon, against the same app and pipeline,
  four builds with an unsigned engine (Flutter 3.41.4, 3.44.5 and 3.47.2) were
  each rejected with ITMS-91065 within about two minutes of external
  submission, while the same 3.47.2 engine signed with a Developer ID cleared
  the automated check. The bundle identifier made no difference. Upload,
  `altool --validate-app`, processing to `VALID` and internal TestFlight all
  pass either way — only external Beta App Review exercises this.

### Changed

- **Flutter 3.47.1 → 3.47.2.** The tvOS patch set applied to the new tree with no
  changes at all (20/20 patches, zero content churn), and none of the upstream
  build-graph classes the CLI mirrors — `KernelSnapshot`, `CopyFlutterBundle`,
  `DartPluginRegistrantTarget`, `AotElfRelease` — moved. Engine artifacts rebuilt
  from the 3.47.2 tree (Dart 3.13.2), unsigned.

- **The app embeds and signs the Flutter engine itself, instead of letting Xcode
  do it from a Swift package.** This is the pipeline upstream Flutter moved back
  to in [flutter/flutter#181739](https://github.com/flutter/flutter/pull/181739)
  and still uses.

  Until now the engine was vended to the build as a SwiftPM `.binaryTarget` on
  `Flutter.xcframework`, pulled into the bundle transitively through the plugin
  umbrella. Xcode embedded it but never signed it — undocumented behaviour that
  a separate "Sign Flutter.framework" phase had to compensate for, and that
  leaves an unsigned engine in the bundle the moment that phase does not run.

  Three explicit steps replace it. `flutter-tvos build/run` stages the engine at
  `tvos/Flutter/Flutter.framework` as before; a new **"Prepare Flutter
  framework"** scheme pre-action (and the CLI itself) copies it into
  `BUILT_PRODUCTS_DIR`, where SwiftPM target compiles look for frameworks; and a
  new **"Embed Flutter.framework"** build phase copies it into the app —
  without the compile-time-only `Headers`/`Modules` — and signs it with the
  app's own identity. The generated `FlutterFramework` package is now empty: it
  exists only so each plugin's `../FlutterFramework` dependency resolves.

  Existing projects keep working untouched: a Runner project without the new
  phases stays on the old binary-target package and its "Sign Flutter.framework"
  phase, with a build warning pointing at the migration. Federated plugins need
  no change — their manifests already declare the dependency the same way
  upstream's do.

- **Origin-signing the engine artifacts is now optional** — because the CLI
  signs the engine locally with your own Developer ID before the build embeds
  it (above), not because an app-identity re-sign of the embedded copy would
  satisfy ITMS-91065. It does not. `engine/build.sh` no longer refuses to
  `--publish` without `--signing-identity`, and `engine/verify_artifacts.sh`
  verifies whatever signature an artifact carries rather than demanding a
  Developer ID one — naming the authority, so an ad-hoc signature is no longer
  reported the same way as a Developer ID. `TVOS_ENGINE_REQUIRE_ORIGIN_SIGNING=1`
  restores the strict gate, and passing `--signing-identity` now sets it
  automatically.

### Added

- **Device builds now fail if the built app has no engine, or an engine whose
  signature does not verify.** A stale, hand-edited or partially migrated Runner
  project can embed no engine at all, or embed one without signing it; an
  unsigned engine uploads fine and passes internal TestFlight before being
  rejected at external Beta App Review with ITMS-91065, so it is caught at
  build time instead.

## [1.8.0] - 2026-08-24

### Added

- **Dart build hooks now run for tvOS, and are told they are building for
  tvOS** rather than for the iOS family.

  A build hook can produce *data* assets: files generated on the host by
  ordinary Dart and chosen for the platform being built, which is how a 3D or
  shader package compiles its GPU bundles. tvOS skipped that pass entirely,
  because the same pass also carries Dart *code* assets, which a tvOS app never
  uses — its plugins are native and resolved by the package manager.

  Skipping it meant such a package shipped whatever its generated directory
  happened to hold: output left behind by a macOS or simulator build of the same
  tree, or nothing at all. Neither failed the build, so the app simply rendered
  wrong.

  The pass now runs, driven directly rather than through flutter_tools'
  translation layer, which maps its own closed set of target platforms onto the
  hooks protocol and has no tvOS in it. A hook is told `target_os: tvos`, so a
  package picking a per-platform output picks the right one instead of guessing.
  Hot reload runs the same pass, so a reload and a build no longer disagree.

  Code assets are requested and then discarded — the protocol carries the target
  OS inside the code-asset config, so asking is the only way to say `tvos` — and
  nothing a code-asset hook produces is installed into a tvOS app. The app
  bundle is unchanged.

  **Requires `flutter config --enable-dart-data-assets`.** Dart data assets are
  off by default. With them off the pass does not run at all and says so,
  naming the packages whose hooks were skipped and the command that turns them
  on — running the hooks to collect assets nobody asked for would be cost
  without benefit, and cost that can fail a build.

  An app with no hook-carrying packages is unaffected. A hook that cannot cope
  with an unfamiliar target OS makes the pass retry under the iOS-family name it
  understands, so apps that built before still build; `package:code_assets`
  throws on an unknown OS until 2.0.0, which `objective_c` and so most plugin
  graphs inherit today.

  **Known boundary: a hook cannot tell device from simulator.** The protocol
  carries that in a per-OS sub-config — `IOSCodeConfig.targetSdk`, and there is
  an Android and a macOS one — and there is no tvOS sub-config to carry it in.
  Both builds are arm64, so a device build and a simulator build hand a hook
  byte-identical input and share one hook cache entry. A hook that ships source
  is unaffected; one that precompiles per-platform binaries is not, and a Metal
  library built for `appletvos` will not create pipelines on the simulator or
  the reverse. The iOS-family fallback does keep the distinction, so on this one
  point the fallback is better off than the accurate path.

  One case does regress, and it is the price of running hooks that never ran
  here before: an app whose hook fails for a reason that is not the target OS —
  a missing Rust toolchain, a compile error — built on 1.7.0 and fails on 1.8.0.
  The retry cannot help there, because every failure reaches this pass as the
  same empty result; the hook's own error is printed above the failure, and the
  build stops rather than shipping assets it could not produce.

  This release is CLI-only. The Flutter revision and the engine artifacts are
  the pair 1.7.0 shipped, so `flutter-tvos precache` has nothing new to fetch.

## [1.7.0] - 2026-08-20

### Changed

- **Upgraded to Flutter 3.47.1**, with the engine artifacts rebuilt against it.

  Nothing tvOS-facing moved. None of the files the tvOS patch set touches
  changed between 3.47.0 and 3.47.1, `shell/platform/darwin` is untouched, and
  the five Dart SDK files behind the platform-identity patches are identical at
  both revisions. Upstream's changes land in `flutter_tools`, the Linux and
  Windows embedders, and an Impeller compiler path fix.

  The engine was rebuilt regardless, because `dart_revision` moved and AOT
  snapshots are keyed to the Dart SDK hash: a profile or release build compiled
  against the previous artifacts fails to load with an SDK-hash mismatch. For
  the same reason, upgrading the CLI without the matching engine — or the
  reverse — is not supported; `flutter-tvos precache` pulls the pair.

### Fixed

- **An Xcode archive no longer silently ships a payload built for a different
  mode** (#65).

  The Runner project runs no Dart build. Its phases copy whatever the last
  `flutter-tvos build/run` staged into `tvos/Flutter`, and the engine comes from
  the `Flutter.xcframework` that same run copied in — so Xcode's configuration
  never had any influence on the Flutter payload. Building or archiving Release
  after a debug run therefore shipped the **debug/JIT engine** and a
  `kernel_blob.bin` inside a release app.

  That build installs and runs fine from Xcode, because a development signature
  permits the JIT pages the VM needs. Installed from TestFlight or the App
  Store, where the distribution signature carries no `get-task-allow`, the VM
  cannot get executable pages at all: the app launches, the launch screen
  paints, and the first Flutter frame never arrives — a blank screen with no
  crash. Nothing upstream caught it either: `altool --validate-app`, the upload
  and App Store processing all accept such a build without a warning.

  `Generated.xcconfig` now records `FLUTTER_BUILD_MODE`, and the app template
  gained a **"Check Flutter build mode"** build phase — first in the target, so
  it runs before anything copies a payload in — that fails the build when the
  staged mode does not match the configuration, naming the exact command to
  run. A profile payload under the Release configuration is only a warning
  (`flutter-tvos` drives profile builds through that configuration, and they do
  run), and an unset `FLUTTER_BUILD_MODE` from an older CLI is a warning too.

  Existing projects keep their old phase list — `project.pbxproj` is written
  once at `create` time and never rewritten on build — so device builds now
  print a warning naming the risk. The mitigation that works everywhere is to
  run the release build immediately before each archive; `flutter-tvos create .`
  will **not** add the phase to a project that already has a `tvos/` directory,
  and now says so rather than exiting silently.

## [1.6.0] - 2026-08-14

### Changed

- **The minimum tvOS deployment target is now 15.0, up from 13.0.**

  Not a choice — upstream Flutter raised `ios_deployment_target` from `13.0` to
  `15.0` between 3.44.8 and 3.47.0, and the tvOS engine takes its deployment
  target from that same variable. The shipped `Flutter.framework` declares
  `minos 15.0` in all four variants (the previous engine declared `12.0`).

  Everything that encodes the floor moves with it, because leaving them behind
  produced an app that *claimed* tvOS 13 while embedding a framework that
  refuses to load below 15 — it builds and runs on any current Apple TV, so
  nothing catches it until a user on an old OS launches the app, or App Store
  validation rejects the archive for the `MinimumOSVersion` / `minos` mismatch
  (ITMS-90208):

  - `_kTvosMinimumOSVersion` in `lib/build_targets/application.dart`, which is
    what `-mtvos-version-min` / `-mtvos-simulator-version-min` stamp onto the
    AOT `App.framework`
  - `TvosSwiftPackageManager.kDefaultDeploymentTarget`, i.e. `.tvOS("15.0")` in
    the generated SwiftPM manifest
  - the app template's `Podfile` and all three `TVOS_DEPLOYMENT_TARGET`
    configurations in `Runner.xcodeproj`
  - the generated-plugin podspec and `Package.swift` templates
  - the bundled `flutter_tvos` podspec, and its example app

  **No Apple TV hardware is dropped.** Every model that can run tvOS 13 can run
  tvOS 15 or later, so this affects only devices that have not been updated.

  Existing projects keep whatever their `tvos/` directory already declares —
  regenerate with `flutter-tvos create .` to pick up 15.0, or raise
  `TVOS_DEPLOYMENT_TARGET` and the `Podfile` platform line by hand.

- Bumped the pinned Flutter SDK to **3.47.0** (`4cf24164`) and the tvOS engine
  artifacts to **`engine-495915c`**.

  Three upstream API changes landed in the code that deliberately shadows
  `flutter_tools`' build graph, and none of them surfaces until a real build:

  - `DartBuild` became `LinkHooks`. `TvosCopyFlutterBundle` mirrors upstream's
    `build()`, which loads the hook result. Rename only.
  - `LLDB` now requires an `XcodeProjectInterpreter`.
  - `KernelSnapshot` gained a `recorded_uses.json` output, declared whenever the
    record-use experiment is on — which is by default, on every channel.
    `TvosKernelSnapshot` inherits that output list, so its mirrored `build()`
    has to produce the file (`--recorded-uses` in AOT, an empty file in JIT) or
    the build fails on an output nothing wrote.

  Platform identity holds on 3.47.0: `os=tvos isIOS=true isTvOS=true
  target=TargetPlatform.iOS`, verified on a tvOS 17.5 simulator and a physical
  Apple TV 4K in debug, profile and release. The `targetOS: null` plus
  patched-compile-SDK path still keeps the platform getters runtime-resolved
  rather than const-folded to `ios` under AOT.

- Engine artifact releases are now tagged with the engine repository's commit
  SHA (`engine-<sha>`) instead of `v1.0.x-flutter<version>`.

  The old tag embedded a Flutter version in the artifact's identity, which went
  stale the moment a patch set was reused across Flutter releases — 3.44.9
  shipped on artifacts tagged 3.44.8 because the Dart revision was unchanged,
  and the tag then actively misled. A SHA names what was built rather than what
  it happened to be built for, matching how `flutter.version` pins the SDK. The
  `engine-` prefix is required: GitHub rejects any ref that is exactly 40 or 64
  hex characters as ambiguous with a commit id.

### Fixed

- **On-device debug: hot reload, hot restart and DevTools were silently dead.**

  `flutter-tvos run -d <appletv> --debug` launches with
  `--vm-service-host=0.0.0.0`, so the URI the Dart VM prints carries a host the
  Mac cannot dial and has to be rewritten to the device's LAN address. That
  rewrite got a **single 10-second mDNS query**, and when it lost the race with
  Bonjour propagation it returned the `0.0.0.0` URI anyway. The resident runner
  accepts it and retries forever:

  ```
  SocketException: Connection refused, address = 0.0.0.0, port = 59104
  ```

  The session looks alive — the app on the TV is completely healthy — while hot
  reload, hot restart and DevTools do nothing, and nothing says why.

  mDNS is now polled in 5-second attempts up to 60 seconds (override with
  `FLUTTER_TVOS_MDNS_TIMEOUT_SECONDS`, which warns rather than silently
  defaulting if given something unusable). The port match is kept so a stale
  copy of the same bundle id still running on the TV cannot win the lookup, and
  a first-attempt missing-permission failure no longer aborts a run that later
  attempts would rescue.

  The loop paces itself against the attempt window rather than assuming each
  query consumed it. When macOS denies Local Network access the query fails in
  milliseconds, so an unpaced retry would spin for the whole budget — and since
  that path prints the permission instructions on every call, it would bury the
  explanation under thousands of copies of another message.

  When nothing resolves, the run now **exits on the explanation** naming Local
  Network permission. Returning the dead URI let the runner retry `0.0.0.0`
  forever; returning success with no URI was no better, because the runner turns
  an absent URI into "connection to device ended too early" — an unrelated error
  blaming the device connection. The app is left running on the TV either way.

  `devicectl` cannot substitute for Bonjour here. A LAN-paired Apple TV reports
  `tunnelState: "disconnected"` with no `networkAddresses` and no
  `localHostnames` — but it *does* still list `potentialHostnames`, and those
  `*.coredevice.local` names are registered locally by `remoted` only while a
  tunnel to that device is up. With the tunnel down they resolve for no process
  on the machine. Any host devicectl offers is therefore checked with a real
  lookup before it is used, so this bonus path can never pre-empt the Bonjour
  retries with a URI nothing can dial.

  **Behaviour change for automated runs.** An mDNS miss used to degrade (the
  session stayed up, hot reload was quietly dead); it is now a hard failure. For
  anything running `flutter-tvos run` against a device unattended — CI without
  Local Network permission, say — this turns a partially-working run into a
  failing one. That is the intent, but it is a new way for such a job to go red.

- The generated tvOS `dart_plugin_registrant.dart` no longer hardcodes its
  `// @dart = 3.9` language-version marker; it is now derived from the Flutter
  SDK in use. The hardcoded value made the kernel compile fail ("The specified
  language version 3.9 is too high") on any Flutter shipping an older Dart.

### Tests

- The unit suite now runs with `TMPDIR` resolved through its symlinks.

  Flutter 3.47.0 added an FS guard to the test harness that rejects writes
  outside the system temp directory, but it resolves symlinks only when
  computing the allowed root — not on the path it checks. On macOS `$TMPDIR` is
  `/var/folders/…` behind a `/var` → `/private/var` symlink, so the two never
  compare equal and roughly 30 tests fail, including ones that reach temp only
  through `flutter_tools`' own `LocalFileSystem`. Resolving `TMPDIR` removes the
  mismatch at the source and leaves the guard armed;
  `FLUTTER_TEST_DISABLE_FS_GUARD` would instead switch off the thing that stops
  a stray test writing to `$HOME`. Applied in both workflows and documented in
  `test/README.md`.

## [1.5.1] - 2026-08-12

### Changed

- Bumped the pinned Flutter SDK to **3.44.9** (`6b182d2c7585`).

  Engine artifacts stay at `v1.0.2-flutter3.44.8`. 3.44.9 pins the same Dart
  revision (`d684a576`) as 3.44.8, so the existing artifacts remain AOT-valid
  and no engine rebuild or re-signing is needed. The only engine-tree changes
  in 3.44.9 are Android lint/SDK bundle files, which tvOS does not build.

  The build-graph overrides in `lib/build_targets/application.dart` needed no
  changes: 3.44.9 touches nothing under `build_system/`, and leaves
  `KernelSnapshot.build()` and `KernelCompiler.compile` untouched.

  Tooling-side, 3.44.9 adds an LLDB stop hook (`thread backtrace all` then
  `detach`) inside `LLDB.attachAndStart`, so a crashed app no longer hangs with
  the debugger attached. `TvosDevice` drives that same class for on-device JIT
  debugging and picks the fix up for free — the hook only fires on a real
  process stop, and the tvOS JIT breakpoint script returns `False` (never
  stops), so steady-state debug sessions are unaffected.

## [1.5.0] - 2026-08-05

### Added

- `flutter-tvos versions` — lists the Flutter versions this checkout can be
  switched to, read from the repository's release tags.
- `flutter-tvos use <version>` — switches the checkout to another Flutter
  version, then re-bootstraps so the vendored SDK and the pinned engine
  artifact move together. Refuses to run over uncommitted changes unless
  `--force` is passed, and the switch is a detached checkout rather than a
  reset, so no branch pointer is moved.

### Changed

- Engine artifacts updated to `v1.0.2-flutter3.44.8` (origin-signed for ITMS-91065
  compliance, plus key-data support on the Siri Remote path). The engine now sends
  key events on both `flutter/keyevent` and native key-data channels — apps using
  standard `Focus`/`FocusTraversal`/`Shortcuts` still work unchanged (the framework
  bridges either source), and the key-data channel adds future-proofing against
  `RawKeyboard` deprecation plus correct physical codes for media keys.

### Removed

- `flutter-tvos build` no longer offers upstream's platform subcommands: `aar`,
  `apk`, `appbundle`, `bundle`, `ios`, `ios-framework`, `ipa`, `macos`,
  `macos-framework`, `swift-package` and `web`. They were inherited by accident
  from upstream's `BuildCommand` and were never supported or tested here;
  `build ios` in particular would have built an iOS app against an engine
  compiled for tvOS. `build tvos` is unaffected.
- `flutter-tvos channel` and `flutter-tvos downgrade`. Both operated on the
  vendored SDK and broke the `flutter.version` to engine-artifact pin. Use
  `flutter-tvos versions` and `flutter-tvos use <version>` instead.

### Fixed

- `flutter-tvos upgrade` no longer moves the checkout with `git reset --hard`.
  It now uses `git checkout --force --detach`, which produces an identical
  working tree without rewriting whatever branch happened to be checked out —
  `reset --hard` silently discarded commits that had not been pushed, and
  `git status` said nothing about it afterwards. The existing
  uncommitted-changes guard and `--force` are unchanged.

- `flutter-tvos create --platforms=tvos .` no longer names the project `.`.
  The command derived the package name from the raw output-directory argument,
  so a `.` target produced `name: .` in `pubspec.yaml` (and a `.App` widget
  class). It now uses the same resolution as stock `flutter create`:
  `--project-name` if given, else the `name` of an existing `pubspec.yaml`,
  else the basename of the *normalized absolute* directory path — and the
  result is validated, so a directory like `my-tv-app` fails with
  "not a valid Dart package name" instead of scaffolding a broken project.

  Without `--platforms=tvos` the damage was quieter but still there: upstream
  `flutter create` resolved the Dart package name correctly, while the `tvos/`
  runner we add on top got `CFBundleName = .` and a bundle identifier that
  collapsed to a bare `com.example` — shared by every project created that way.
  If you generated a project with `create .`, check
  `tvos/Runner/Info.plist` and `PRODUCT_BUNDLE_IDENTIFIER` in
  `tvos/Runner.xcodeproj/project.pbxproj`.

## [1.4.3] - 2026-07-25

### Changed

- Bumped the pinned Flutter SDK to **3.44.8** (`058e0af2c2b5`).
- Engine artifacts are now `v1.0.1-flutter3.44.8`, rebuilt from source against
  the 3.44.8 tree rather than republished.

The range is quoted from 3.44.6 rather than 3.44.7 because the 3.44.7 artifacts
were republished 3.44.6 binaries, so 3.44.6 is the last version whose engine was
actually compiled.

Nothing in that range changes tvOS behaviour. `DEPS` is unchanged, so Dart stays
at `d684a576` (a gclient `dart_revision` pin, not a submodule) and the SDK hash
our AOT artifacts embed does not move. The engine-source changes are Android-side
(`AccessibilityBridge.java`, `FlutterRenderer.java`, the Android toolchain GN
file), an ASan-only copy rule in `darwin/ios/BUILD.gn`, a host-architecture fix
for the clang path in `copy_info_plist.py`, plus test- and CI-only files.
`impeller/` is untouched.

One of those does reach the shipped framework, and it accounts for the size
delta: `copy_info_plist.py` generates the `Info.plist` embedded in
`Flutter.framework`, and in this range its `subprocess.check_output` gained
`text=True`, changing the recorded clang version from a bytes repr to a plain
string. The rebuilt zips therefore differ from 3.44.7 by a small, explained
amount rather than by build noise:

    host_debug_unopt.zip           +3        (no framework)
    host_release.zip               +4        (no framework)
    tvos_debug_sim_arm64.zip     +546
    tvos_profile_arm64.zip      +1191
    tvos_debug_arm64.zip        +1193
    tvos_release_arm64.zip      +1204

The two host zips embed no `Flutter.framework` and moved 3-4 bytes; all four
that do embed one moved 546-1204.

On the tooling side, 3.44.8 changes `UnpackDarwin.thinFramework` to run
`lipo -verify_arch` once per architecture (an Xcode 27 fix). flutter-tvos does
not use `UnpackDarwin` — it copies the engine framework itself — so nothing
needed mirroring.

The upstream build-graph types this CLI depends on are byte-identical to
3.44.7, so the tvOS overrides are unchanged. Note the relationships differ, and
they carry different risk on a future upgrade: `TvosKernelSnapshot`,
`TvosCopyFlutterBundle` and `TvosAotElfRelease` are true subclasses and inherit
upstream fixes, whereas `TvosDartPluginRegistrantTarget` extends `Target`
directly and *replaces* the stock `DartPluginRegistrantTarget` — a replacement
inherits nothing, so upstream drift there is a behavioural risk rather than a
non-event. `tvosGenSnapshotArgs` similarly mirrors `AOTSnapshotter.build` in
`base/build.dart` (untouched in this range) and belongs on the same
keep-in-sync checklist.

Verified against the freshly built artifacts, extracted through `precache`
after clearing `engine_artifacts/` so no stale extraction could be reused:

    verify_artifacts.sh   all checks pass, including the designated-requirement
                          origin signature, the on-device JIT RWX fix, and the
                          platform-identity patch in both host SDKs
    dart analyze lib/     0 errors, 0 warnings (135 infos)
    CLI suite             297 passed
    JIT/debug, tvOS 17.5 simulator
                          builds, installs, launches and renders; zero
                          "Target OS is incompatible" errors; 10/10 FFI symbols
                          exported; hot reload and hot restart both verified by
                          asserting the reloaded code actually ran
    Apple TV 4K, tvOS 26.5
                          debug/JIT (including hot reload over the wireless
                          tunnel), profile and release: install, launch, render,
                          10/10 FFI symbols in each

Platform identity in all four of those modes:
`Platform.operatingSystem == "tvos"`, `Platform.isIOS`, `Platform.isTvOS` and
the package-level `FlutterTvosPlatform.isTvos` all true, with
`defaultTargetPlatform == TargetPlatform.iOS`.

The 17.5 run is the one that matters for shaders: tvOS 26 tolerates a wrong
metallib platform triple and older runtimes do not.

## [1.4.2] - 2026-07-21

### Changed

- Bumped the pinned Flutter SDK to **3.44.7** (`84fc5cbb223b`).
- Engine artifacts are now `v1.0.1-flutter3.44.7`. These are **byte-identical**
  to `v1.0.1-flutter3.44.6`, republished under the new name rather than
  rebuilt: nothing in 3.44.7 reaches the tvOS engine. The only functional
  change in the range is Android-side (`FlutterRenderer.java`), `DEPS` is
  byte-identical, the Dart submodule is unchanged, and `darwin/`, `ios/` and
  `impeller/` are untouched. The remaining commits are CI config and changelog
  text.

Verified with these artifacts against the 3.44.7 SDK before shipping: AOT on a
physical Apple TV 4K (tvOS 26.5) keeps platform identity intact
(`operatingSystem=tvos`, `isTvOS=true`), and a JIT/debug run on a tvOS 17.5
simulator is clean with zero `Target OS is incompatible` errors, so the
metallib fix from 1.4.1 still holds on older runtimes.

### Fixed

- `Platform.isTvOS` now compiles in **debug** builds. It previously worked only
  in profile/release: debug compiled against the stock Flutter SDK, which does
  not declare the getter, so an app using the API the README recommends failed
  to build with `Member not found: 'isTvOS'`. Present since the getter was
  introduced — reproduced identically on 1.4.1 — and easy to miss because the
  *values* (`operatingSystem`, `isIOS`) resolve at runtime from the device
  engine in JIT and are correct in every mode; only the new member was missing
  from the type checker's view.

  Debug now compiles against the same patched `flutter_patched_sdk` as profile,
  which the `host_debug_unopt` artifact already shipped. Verified on a tvOS 17.5
  simulator (`isTvOS=true` in debug, `isAndroid`/`isMacOS` unaffected), AOT on a
  physical Apple TV 4K is unchanged, and hot reload still works.

<!-- Contributors: add entries for user-visible changes here (see CONTRIBUTING.md).
     Do not add a version heading or bump pubspec.yaml — maintainers assign
     versions at release time. -->

## [1.4.1] — 2026-07-19

Refreshes the pinned engine to **Flutter 3.44.6** (`ee80f08b`, Dart 3.12.2).

### Engine / SDK
- Bumped `bin/internal/flutter.version` to `ee80f08b` (Flutter 3.44.6) and
  `bin/internal/engine.version` to `v1.0.1-flutter3.44.6`.
- Rebuilt and origin-signed all six engine artifact variants from the 3.44.6
  source tree, against tvOS SDK 26.5 (Xcode 26.6).
- All 17 tvOS engine patches apply unchanged: the 3.44.5 → 3.44.6 delta touches
  only `flutter_tools` and the Android Gradle plugin, so no patched file moved.
- Dart revision is unchanged from 3.44.5, so this is not an SDK-hash-breaking
  roll — the artifacts were rebuilt anyway to keep the engine tag and the SDK
  pin in lockstep.

### Fixed
- **Apps no longer crash on first frame on tvOS simulators older than 26.** The
  simulator engine embedded Impeller metallibs compiled for the *iOS* simulator
  (target triple `air64-apple-ios13.0.0-simulator`), because the shader build
  assumed the tvOS simulator would load iphonesimulator libraries fine — it runs
  on the host Mac GPU, after all. Metal actually validates the library's target
  platform when a pipeline is created, so on a tvOS 17.5 simulator every one of
  the ~60 render pipelines failed with `Target OS is incompatible` and the engine
  aborted with a `raw_ptr` check failure. tvOS 26 tolerates the mismatch, which
  is why it only showed up on older runtimes. The simulator engine is now built
  against the AppleTVSimulator SDK (`air64-apple-tvos13.0.0-simulator`). Device
  builds were never affected. Requires the engine bump to
  `v1.0.1-flutter3.44.6`. (#38)
- **Debug builds launched outside `flutter-tvos run` on a physical Apple TV no
  longer crash during plugin registration.** The debug engine refuses to start
  without an attached debugger, so the plugin registry hands back nil
  registrars — which crashed the generated registrant with an unsymbolized
  SIGSEGV blaming whichever plugin registered first. The registrant now probes
  the registry once, logs a clear "engine is not running" message explaining
  the `flutter-tvos run` requirement, and skips registration instead of
  crashing. (#37)

### Upstream fixes picked up
- Flutter 3.44.6 hotfixes for a native-assets crash on Linux custom devices and
  for jniLibs staging in the Android Gradle plugin. Neither affects tvOS builds;
  they ship because the SDK pin moves as a whole.

## [1.4.0] — 2026-07-11

Ships the last of the App Store submission blockers: the engine artifact is now
**origin-signed** (ITMS-91065), and this release clears several validation
blockers, adds Dart pub workspace support, and re-signs the SPM-embedded engine
for device installs. Same Flutter 3.44.5 engine build as 1.3.3, re-published
signed (`bin/internal/engine.version` → `v1.0.1-flutter3.44.5`).

### Engine / signing (ITMS-91065)
- **The tvOS engine artifact now ships origin-signed.** Flutter is on Apple's
  "commonly used third-party SDK" list, so every app embedding it is checked at
  external Beta App Review / App Store review for the SDK provider's origin
  signature. Our artifacts shipped unsigned, so apps were rejected with
  ITMS-91065 ("Missing signature") — only at external review, after passing
  local build, upload, and internal TestFlight. An app-identity re-sign at
  export does **not** satisfy the check; the artifact itself must carry the
  origin signature. `Flutter.framework` / `Flutter.xcframework` are now signed
  at engine-packaging time (Developer ID Application, hardened runtime + secure
  timestamp), mirroring how flutter.dev signs its iOS artifacts.
- `build.sh` gained `--signing-identity` and refuses to `--publish` without
  one; `verify_artifacts.sh` fails the release if any tvOS engine is not
  origin-signed. (Both live in the separate `fluttertv/engine` repo, not this
  one.)

### Fixed
- **Custom fragment shaders now render on tvOS (Metal).** `TvosCopyFlutterBundle`
  inherited upstream's asset copy, which hard-codes `TargetPlatform.android` and
  so bundled shaders with SkSL/GLES/Vulkan stages only — every `.frag` failed at
  runtime with "does not contain appropriate runtime stage data for current
  backend (Metal)". It now mirrors the copy with `TargetPlatform.ios` so shaders
  carry the Metal runtime stage. (#34)
- **Apps that are members of a Dart pub workspace now register their tvOS
  plugins.** Under `resolution: workspace`, `dart pub get` writes
  `package_config.json` only at the workspace root — each member gets a
  `workspace_ref.json` pointer instead. Plugin discovery read the member's own
  `.dart_tool/package_config.json`, found nothing, and silently produced a
  binary with no plugins registered (no warning). It now walks up to the
  workspace root's `package_config.json` and resolves each relative `rootUri`
  against it. (#29, #32)
- **CocoaPods build-script phases get `FLUTTER_ROOT` and
  `flutter_export_environment.sh`.** Pod script phases that reference them no
  longer fail on a clean checkout. (#33)
- **AOT intermediates no longer leak into `flutter_assets`.** `gen_snapshot`'s
  `snapshot_assembly.S`/`.o` were written under `build/tvos/`, which the asset
  copier mirrors into the app bundle — shipping stray `.S`/`.o` files that App
  Store validation rejects. They now go to the build's `.dart_tool` working
  directory, and the asset copier also skips any stale `aot/` / `Profile-` dirs.
- **`App.framework`'s deployment target matches its `MinimumOSVersion` (13.0).**
  The AOT clang steps omitted the min-version flag, so `LC_BUILD_VERSION`'s
  `minos` was stamped with the SDK version (e.g. 26.0) — rejected by App Store
  validation as ITMS-90208. Both clang calls (assemble + link) now pass the
  correct `-mtvos-version-min` / `-mtvos-simulator-version-min` flag.
- **The tvOS app-icon template ships a complete asset catalog.** Newly created
  projects now include `@2x` images for every brand-asset layer and the Top
  Shelf Image Wide asset, both required by App Store asset validation.
- **Clean release builds no longer ship without `flutter_assets`.** The asset
  copy probed for `kernel_blob.bin`, which exists only in debug — so on a clean
  checkout a `--release` build found no probe hit, skipped the copy with only a
  trace log, and archived an assetless bundle (missing icons, "Unable to load
  asset"). It now probes `AssetManifest.bin` (written in every mode) and hard
  fails if no assets are found.
- **Generated Xcode phases resolve the app bundle by `WRAPPER_NAME` /
  `CODESIGNING_FOLDER_PATH`, not `PRODUCT_NAME`.** A target with a custom product
  name resolved to a nonexistent path, silently skipping the framework/asset
  copy and the engine re-sign. The "Sign Flutter.framework" phase now also
  hard-fails (rather than warns) when the engine is missing on a signing build.
- **`COCOAPODS_PARALLEL_CODE_SIGN` moved to `Generated.xcconfig`.** It is an
  Xcode build setting consumed by the CocoaPods embed phase, so it had no effect
  in the `.sh` where it was previously written.
- **`flutter-tvos clean` removes `flutter_export_environment.sh`.** A stale copy
  with an absolute `FLUTTER_ROOT` otherwise survived a clean.

### Added
- **Migration warning for app-icon catalogs created before 1.3.4.** The brand
  asset catalog is copied into a project once at `create` time and is never
  regenerated on build (it holds your own icon art), so an existing project
  keeps its incomplete catalog and still fails App Store asset validation with a
  new CLI. Device builds now warn when the catalog is incomplete — checked
  structurally (the Top Shelf Wide role AND the six `@2x` layer images, so a
  half-done hand-migration is still flagged), listing exactly what is missing —
  and the warning is emitted after "Xcode build done." so it is the last thing
  on screen rather than scrolled away by the Xcode build.
- **Migration warning for pre-1.4.0 Xcode projects with a custom product
  name.** `project.pbxproj` is copied in at `create` time and never rewritten on
  build, so an existing project keeps the old build phases that resolve the app
  bundle via `${PRODUCT_NAME}.app`. Default-named projects (`$(TARGET_NAME)` /
  `Runner`) build fine, but a target that overrides `PRODUCT_NAME` can miss the
  real bundle. Device builds now warn and point at regeneration.
- **"Sign Flutter.framework" build phase in generated projects.** Re-signs the
  Swift Package Manager–embedded engine with the app's own identity (as
  CocoaPods' embed script did) so device installs don't carry nested code signed
  by a foreign team; a build-time warning flags projects that lack the phase.
  Note: this does not by itself satisfy Apple's commonly-used-SDK signature
  check (ITMS-91065), which requires an origin-signed engine artifact shipped in
  a separate engine release.

### Tests
- Regression coverage for pub-workspace plugin discovery (verified failing on
  the pre-fix code), the AOT-intermediate leak, the `App.framework` min-version
  flag (both at the flag value and that both AOT clang steps carry it), the
  completed template asset catalog, the structural app-icon migration check
  (including the half-migrated case), and the `FLUTTER_ROOT` /
  `flutter_export_environment.sh` generation for pod script phases (with a parity
  guard that every `.sh` export has a matching xcconfig entry).
- A shader-bundle test drives the real `TvosCopyFlutterBundle` target and
  asserts impellerc is invoked with the Metal runtime stage (guards the #34 fix
  at its production call site, not just the argv builder).
- An AOT-compile test drives the real `compileAotSnapshot` and asserts both
  clang steps carry the tvOS version-min flag (guards the ITMS-90208 fix at its
  production call sites; verified to fail if the flag is dropped).

## [1.3.3] — 2026-07-07

Refreshes the pinned engine to **Flutter 3.44.5** (`f94f4fc7`, Dart
`d684a576`).

### Changed
- Bumped `bin/internal/flutter.version` to `f94f4fc7` (Flutter 3.44.5) and
  `bin/internal/engine.version` to `v1.0.0-flutter3.44.5`.
- Rebuilt all six engine artifact variants from the Flutter 3.44.5 source tree.
  Dart is unchanged (`d684a576`, same as 3.44.3), so the SDK hash is stable and
  AOT loads kernel without an `Invalid SDK hash` mismatch. All six variants
  verified: simulator → `TVOSSIMULATOR`, device (debug/profile/release) → `TVOS`.
- Picks up the Flutter 3.44.4 and 3.44.5 `flutter_tools` fixes shipped in the
  SDK.

### tvOS engine patch set (3.44.5)
- Re-ported `dart_tvos`, `skia_tvos`, and `flutter_impl_tvos` to 3.44.5 upstream
  (Skia refactored `GetGPUFamily` → `initGPUFamily`; iOS embedder context
  shifted).
- Added `accessibility_features_tvos` — the new-in-3.44 `AccessibilityFeatures.swift`
  uses `@available(iOS 18.0, *)` guards for `animatedImages` / non-blinking-cursor
  APIs that are tvOS 18+; widened them to `(iOS 18.0, tvOS 18.0, *)`.
- Restored `dart_virtual_memory_tvos` (excludes tvOS from the Dart VM RX/JIT
  Mach-exception-port workarounds — unavailable on tvOS, needed only by the
  device variants).

## [1.3.2] — 2026-06-22

Refreshes the pinned engine to **Flutter 3.44.3** (`e1fd963c`, Dart
`d684a576`).

### Changed
- Bumped `bin/internal/flutter.version` to `e1fd963c` (Flutter 3.44.3) and
  `bin/internal/engine.version` to `v1.0.0-flutter3.44.3`.
- Rebuilt all six engine artifact variants from the Flutter 3.44.3 source tree.
  This carries the 3.44.3 engine fixes — notably the APNG image decoder
  (`lib/ui/painting/image_generator_apng`). Dart is unchanged (`d684a576`), so
  the SDK hash is stable and AOT loads kernel without an `Invalid SDK hash`
  mismatch.
- All 17 tvOS engine patches apply cleanly on the 3.44.3 tree.
- Picks up the Flutter 3.44.3 `flutter_tools` fixes that ship in the SDK
  (asset hashing, `error_handling_io`, Swift Package Manager, Dart language
  version), since the CLI wraps the pinned SDK unmodified.
- Bundled `flutter_tvos` plugin updated to 1.1.2 (README/docs refresh).
- **`flutter-tvos precache` no longer downloads other platforms' artifacts.**
  With no platform flags it now fetches only the tvOS engine set plus the
  universal artifacts (fonts, patched SDK, host USB-deploy tools); the Android,
  iOS-engine, web, and macOS SDKs are skipped. The stock per-platform flags
  (`--ios`, `--android`, `--all-platforms`, …) still work when passed
  explicitly. The tvOS engine artifacts also now render under a **tvOS Engine**
  header in the same nested tree style as the bundled Flutter SDK.

### Fixed
- **`flutter-tvos create` with no output directory** now prints the usage
  message and exits with code 2 (matching stock `flutter create`) instead of
  crashing with `Bad state: No element`.

## [1.3.1] — 2026-06-16

Refreshes the pinned engine to **Flutter 3.44.2** (`c9a6c484`, Dart
`d684a576`) and fixes tvOS platform identity in AOT (release/profile) builds.

### Fixed
- **`Platform.operatingSystem` / `isIOS` / `isTvOS` are now correct in release.**
  These getters carry `@pragma("vm:platform-const")`, which `gen_snapshot`
  const-folds in AOT from the build's `--target-os`. Stock Flutter passes
  `--target-os ios` for `TargetPlatform.ios` (which tvOS rides), so release
  baked in `operatingSystem == "ios"` and `isTvOS == false` for all app and
  plugin code — debug/JIT was unaffected. `TvosKernelSnapshot` now compiles AOT
  with `targetOS: null` and against the patched `flutter_patched_sdk` from the
  host engine artifact, so the getters resolve at runtime to `"tvos"` exactly as
  debug already did. Verified on a physical Apple TV.
- **Profile builds no longer crash at startup** with `Type '_NetworkProfiling'
  not found in library 'dart.io'`. Profile now compiles against the
  **non-product** host SDK (`host_debug_unopt`) instead of the product
  `host_release` one: the non-product engine looks up entry-point classes (e.g.
  `dart:io` `_NetworkProfiling`) that the product SDK doesn't retain through AOT
  tree-shaking. Mirrors stock Flutter's `flutter_patched_sdk` (profile) vs
  `flutter_patched_sdk_product` (release) split. Release is unchanged.
- **On-device `--debug` (JIT + hot reload) works on tvOS 26.** tvOS 26 denies
  flipping JIT code pages RW→RX via `mprotect` (even with a debugger attached),
  and the iOS dual-mapping RX workaround needs Mach exception-port APIs
  unavailable on tvOS, so the debug VM aborted at `StubCode::Init`
  (`mprotect failed: 13`). The device-debug engine now maps JIT pages **RWX up
  front** (`FLAG_write_protect_code = false`, tvOS device only) — no RW↔RX flip
  to be denied — restoring hot reload on hardware. Verified on a physical Apple
  TV 4K (A15, tvOS 26.5). Debug-only (W+X); AOT release/profile keep W^X; the
  simulator is unaffected.

### Changed
- Bumped `bin/internal/flutter.version` to `c9a6c484` (Flutter 3.44.2) and
  `bin/internal/engine.version` to `v1.0.0-flutter3.44.2`.
- Rebuilt all six engine artifact variants against Dart `d684a576`. Required: a
  Flutter-version-only bump leaves debug/simulator builds working but breaks AOT
  (`gen_snapshot: Invalid SDK hash`) because the old `gen_snapshot` cannot load
  kernel compiled by the new Dart SDK.
- Bundled `flutter_tvos` plugin updated to 1.1.1 (remote-control configure
  handshake retry).

## [1.3.0] — 2026-06-12

Minor release. Adds **Swift Package Manager support** for tvOS apps (the
Flutter 3.44 default) alongside CocoaPods, and a **`flutter-tvos upgrade`**
command. No engine or Flutter SDK change — pinned versions match 1.2.0
(Flutter **3.44.1**, engine `v1.0.0-flutter3.44.1`).

### Added
- **Swift Package Manager support for tvOS apps (default; CocoaPods kept).**
  Newly created apps link a generated `FlutterGeneratedPluginSwiftPackage`
  umbrella that vends the tvOS engine (`FlutterFramework` binary target wrapping
  `Flutter.xcframework`) and every federated plugin shipping a `tvos/Package.swift`.
  The packages are regenerated under `tvos/Flutter/ephemeral/Packages/` on each
  build and wired into the Runner Xcode project (the template now uses
  `objectVersion = 56` + an `XCLocalSwiftPackageReference`; the manual
  `Flutter.framework` embed phase is dropped since SPM now owns linking and
  embedding the engine). `FlutterFramework` is generated inside the umbrella's
  `.packages/` next to the plugin symlinks, so each plugin's own
  `.package(name: "FlutterFramework", path: "../FlutterFramework")` resolves —
  mirroring stock Flutter's layout. Plugins that ship only a podspec keep
  resolving through CocoaPods — the Podfile skips any plugin that has a
  `Package.swift`, so the two never double-link. The plugin porter's generated
  `Package.swift` declares the `FlutterFramework` dependency (so the target can
  `import Flutter`) and names the library product with hyphens
  (`shared-preferences-tvos`) while keeping the underscored module name, matching
  what the umbrella references and what the registrant imports. Verified
  end-to-end with five real federated plugins (`path_provider`,
  `shared_preferences`, `connectivity_plus`, `audioplayers`,
  `flutter_secure_storage`): a method-channel round-trip works on the simulator
  (debug), and a release (AOT) build installs and runs on a physical Apple TV
  with the SPM-linked plugins statically embedded.
- **FFI plugins link via Swift Package Manager too.** An FFI plugin's C symbols
  are resolved at runtime via `dart:ffi` (`DynamicLibrary.process()`), so
  nothing in the compiled app references them; when such a plugin is linked
  statically through the generated `FlutterGeneratedPluginSwiftPackage`
  umbrella, the linker would drop its unreferenced archive member and the
  symbols would be absent from the binary. A plugin therefore declares the
  symbols it exports under `flutter.plugin.platforms.tvos.ffiSymbols` in its
  `pubspec.yaml`; flutter-tvos reads that list and emits a forced reference to
  each symbol in the app's generated `GeneratedPluginRegistrant.m` (a Runner
  source that is always linked), so the static linker pulls the archive member —
  exactly as a method-channel plugin's class reference does. Forced references
  are emitted only for FFI plugins that ship a `tvos/Package.swift`; CocoaPods
  FFI plugins are untouched (they ship dynamic frameworks whose exports already
  survive, and the Podfile keeps resolving them). The CLI stays plugin-agnostic —
  no symbol names are hardcoded. The bundled **`flutter_tvos`** package (1.1.0)
  is the first to use this: it ships a `tvos/Package.swift` and declares its ten
  `ffiSymbols`. Verified in both a simulator-debug build and a device-release
  (AOT) build: all ten symbols are present and dlsym-reachable.
- **`flutter-tvos upgrade`** — upgrades the flutter-tvos toolchain to the latest
  released version. Unlike stock `flutter upgrade` (which moves the bundled
  Flutter SDK toward upstream and would break our pinned Flutter ↔ engine-artifact
  contract), this resets the flutter-tvos checkout to its newest release tag
  (`v<flutter>-tvos.<tool>`, e.g. `v3.44.1-tvos.1.2.0`) — bumping the pinned
  Flutter version and matching tvOS engine artifacts together — then re-runs
  `precache`, `pub get`, and `doctor`. Supports `--verify-only` (check without
  changing anything) and `--force` (discard local changes); refuses to run on a
  dirty checkout otherwise.
- **The bundled `flutter_tvos` package gained SPM support** (1.1.0). It is an
  FFI plugin (an Objective-C shim called via `DynamicLibrary.process()`); it now
  ships a `tvos/Package.swift` so it links statically through the umbrella, with
  its FFI exports marked `__attribute__((used))` / `visibility("default")` so
  they survive dead-stripping. The CocoaPods path is unchanged.

## [1.2.0] — 2026-06-05

Minor release. Upgrades the pinned engine to Flutter **3.44.1**, makes
Impeller's Metal shaders tvOS-native (retiring the per-app
`MetalLibInterposer` hack), and makes on-device **debug + hot reload +
DevTools work over a wireless Apple TV** by mirroring stock Flutter iOS's
lldb→Xcode-debugger launch flow.

### Added
- **On-device wireless debugging that works like stock Flutter iOS.**
  `TvosDevice` mirrors `IOSDevice._startAppOnCoreDevice`: it attaches lldb
  over the wireless CoreDevice tunnel, then resolves the Dart VM Service
  over mDNS at the device's LAN IP, so hot reload (`r`), hot restart
  (`R`), and DevTools (`d`) come for free from the base `HotRunner`.
  Verified end-to-end on a physical Apple TV (tvOS 18.6).

  This requires a matching **engine fix**: the tvOS debug engine now ships
  the `NOTIFY_DEBUGGER_ABOUT_RX_PAGES` Dart-VM hook that lldb breakpoints
  during attach. Without it the attach never completes. The hook is in the
  updated `v1.0.0-flutter3.44.1` engine artifact — existing checkouts must
  run `flutter-tvos precache --force` to pick it up. (Engine change:
  `fluttertv/engine` PR #1.)

  The lldb attach timeout is configurable via
  `FLUTTER_TVOS_LLDB_ATTACH_TIMEOUT_SECONDS` (default 180s) for slow
  networks. If lldb still can't attach, the run falls back to driving the
  **Xcode debugger** (`XcodeDebug.debugApp` via AppleScript against the
  generated `tvos/Runner.xcworkspace` + `Runner` scheme) as a best-effort
  backstop; the first such run prompts to allow controlling Xcode
  (Settings ▸ Privacy & Security ▸ Automation). On failure the tool prints
  actionable guidance (restart the Apple TV to reset the CoreDevice tunnel,
  check Local Network permission, or use the simulator).

### Changed
- **Impeller Metal shaders are now compiled tvOS-native in the engine
  artifact** and embedded in `Flutter.framework`, loading directly on the
  Apple TV GPU exactly like iOS. The per-app `tvos_metallibs/` directory
  and the `MetalLibInterposer` (which swizzled `newLibraryWithData:` to
  swap shaders matched by byte size) are **removed** from the app template
  and the `flutter_tvos` example. Newly created / regenerated projects no
  longer carry the interposer source or the bridging-header entry.

### Fixed
- **App.framework is now embedded for App Store / TestFlight builds**
  ([#18](https://github.com/fluttertv/flutter-tvos/issues/18)). Embedding the
  AOT `App.framework` was previously a post-build step inside the CLI, so it
  only patched the `Runner.app` left in `SYMROOT` and never ran for an Xcode
  `archive`. Archived builds therefore shipped without `App.framework` and
  crashed on launch on a real Apple TV. Embedding now happens inside the Xcode
  project as an **"Embed App.framework" build phase**, which runs for build,
  run, *and* archive, and codesigns the framework with Xcode's resolved
  identity (`${EXPANDED_CODE_SIGN_IDENTITY}`). Projects created before this
  phase existed are unaffected for CLI builds: a backward-compatible fallback
  in `flutter-tvos build/run` still embeds + signs `App.framework` when the
  build phase is absent. (To archive a legacy project directly through Xcode
  for TestFlight, regenerate the tvOS project so it picks up the build phase.)
- **App.framework's `Info.plist` now passes App Store validation**
  ([#18](https://github.com/fluttertv/flutter-tvos/issues/18)). The generated
  plist gained `CFBundleShortVersionString`, `CFBundleSupportedPlatforms`
  (`AppleTVOS`), `DTPlatformName`, `UIDeviceFamily` (`[3]`), and a tvOS
  `MinimumOSVersion`, so the framework no longer fails archive validation for
  missing keys.
- **`flutter_assets` are no longer duplicated one level deep on rebuilds**
  ([#18](https://github.com/fluttertv/flutter-tvos/issues/18)). The asset copy
  used `cp -R <src>/assets <target>/assets` without clearing the target, so a
  second build nested the tree into the existing directory
  (`flutter_assets/assets/assets/…`). The copy now wipes the target first and
  uses a pure-Dart recursive copy, producing an exact mirror every time.

### Engine
- Updated to Flutter **3.44.1**
  (`924134a44c189315be2148659913dda1671cbe99`, Dart 3.12.1).
- Updated `bin/internal/engine.version` to `v1.0.0-flutter3.44.1`.
- Matching tvOS engine artifacts published at
  [`fluttertv/engine-artifacts@v1.0.0-flutter3.44.1`](https://github.com/fluttertv/engine-artifacts/releases/tag/v1.0.0-flutter3.44.1).
  Engine-side changes in that release:
  tvOS-native Impeller metallibs, and an Impeller `StrokedCircle` fix
  that no longer aborts (a debug-build `DCHECK`) when the stroke
  half-width ≥ radius — e.g. the widget inspector outlining a small
  circular element.

### Compatibility
- **Existing apps keep working without changes.** Apps built with an
  older template still ship a `MetalLibInterposer`; against the 3.44.1
  engine its byte-size-keyed swizzle simply finds no match and goes
  inert — the engine's own tvOS-native shaders are used instead. To drop
  the now-dead interposer files, recreate the `tvos/` runner or delete
  `Runner/MetalLibInterposer.*`, `Runner/tvos_metallibs/`, and the
  bridging-header `#import`.

### Tests
- Added `TvosDevice.parseDeviceUdid` unit coverage (extract UDID from
  `devicectl` JSON, null on missing / malformed) in
  `tvos_physical_device_test.dart`.
## [1.1.1] — 2026-05-28

Patch release. No Flutter SDK or engine-artefact change — pinned
versions match v1.1.0.

### Fixed
- `--obfuscate` and `--split-debug-info` are now honoured by
  release/profile (AOT) builds. The tvOS AOT step runs `gen_snapshot`
  directly (rather than going through upstream `AOTSnapshotter`), and
  previously dropped these flags entirely — the build succeeded but the
  `App` binary kept readable Dart symbols and the split-debug-info
  directory stayed empty. The gen_snapshot invocation now forwards
  `--obfuscate`, the `--dwarf-stack-traces` / `--resolve-dwarf-paths` /
  `--save-debugging-info=<dir>/app.tvos-arm64.symbols` trio, and any
  `--extra-gen-snapshot-options`, matching upstream
  `AOTSnapshotter.build` (issue #10).

## [1.1.0] — 2026-05-24

Minor release — the "porter release". Adds the entire
`flutter-tvos plugin port` command for scaffolding federated
`*_tvos` plugins from existing iOS / macOS plugins, first-class
`flutter-tvos create --platforms=tvos`, a build-time nudge for
plugins missing tvOS support, and a handful of build-pipeline
fixes. No Flutter SDK or engine-artefact change — pinned versions
match v1.0.1.

### Added
- **`flutter-tvos plugin port` — new command.** Scaffolds a
  federated `<plugin>_tvos` sibling from any existing iOS or macOS
  Flutter plugin. The source plugin is never modified. Source
  loaders: positional local path, `--from-pub <name>`, or
  `--from-git <url> --ref <ref>`. The 11 packages published at
  [`fluttertv/plugins`](https://github.com/fluttertv/plugins) /
  [pub.dev/publishers/fluttertv.dev](https://pub.dev/publishers/fluttertv.dev/packages)
  were all produced this way. Built in 7 phases — scaffold → copy
  native verbatim → Swift transformer → Objective-C transformer →
  `--include-example` → fetch loaders → polish. The transformer:
  - widens Swift `#if os(iOS)` / `#elseif os(macOS)` and
    Objective-C `#if TARGET_OS_IOS` so tvOS follows the iOS branch
    (UIKit / AVFoundation / Flutter embedder shape);
  - widens `@available iOS X, *` / `#available` /
    `API_AVAILABLE(ios())` to also list `tvOS X` (Apple ships
    those symbols on tvOS at the same OS version);
  - matches a compatibility database of tvOS-incompatible APIs
    (WebKit, SafariServices, LocalAuthentication, CoreLocation,
    CaptiveNetwork, NEHotspot, StoreKit code-redemption,
    `UIPasteboard`, `AVAudioSession` Bluetooth / speaker options,
    CoreTelephony, GoogleSignIn SDK, …) and either strips the
    import + stubs the enclosing method-channel handler, or wraps
    type-level uses behind `#if !os(tvOS)` (graceful partial port —
    package still compiles with the feature disabled);
  - collapses modern multi-target SwiftPM packages (Swift API +
    `_objc` / `_ios` / `_macos` siblings) into one CocoaPods module,
    dropping the macOS-only target;
  - emits a buildable Swift skeleton for FFI / native-assets
    plugins (`dart:ffi` + `package:objective_c` + `hook/build.dart`)
    that the tvOS toolchain can't build for as-is, so the user
    still gets a working scaffold to hand-finish;
  - prunes cross-platform Dart from the generated `lib/` —
    `_plus`-style packages bundle Linux / Windows / Web / macOS /
    Android implementations alongside the iOS one; none reachable
    at runtime on tvOS, and their transitive imports
    (`package:web`, `flutter_web_plugins`, `win32`, `package:nm`,
    …) aren't in the generated pubspec, so shipping them inflates
    the package and breaks `pana` / `dart pub publish` analysis.
  Every transformation is recorded in a `PORTING_REPORT.md`
  written alongside the package.
- **`flutter-tvos create --platforms=tvos` / `--tvos-only`** —
  first-class tvOS-only project scaffold. No more
  "create-iOS-then-strip" — the generated project ships a
  `tvos/` Apple TV target only, with no iOS / Android / web /
  desktop platforms to delete by hand.
- **Build-time warning for plugins missing tvOS support.** During
  `flutter-tvos build/run`, each plugin in the app's dep graph
  that has a FlutterTV-published `<name>_tvos` sibling the user
  hasn't added is surfaced as a one-line warning, e.g.
  `audioplayers_tvos is available on pub.dev under the fluttertv.dev
  verified publisher. Did you forget to add it to pubspec.yaml?`.
  Keyed on the user-facing aggregator name, so the federated iOS
  implementation (`audioplayers_darwin`) and platform-specific
  siblings (`audioplayers_android`, `audioplayers_linux`, …) don't
  produce duplicate or noisy warnings. Plugins outside the
  curated list are silently ignored.
- **`doc/port-plugin.md`** — proper user guide for `plugin port`,
  matching the existing `doc/` style: quick start, full flag
  reference, what the transformer does and doesn't do, after-
  porting workflow, troubleshooting.

### Fixed
- `flutter-tvos build/run` now reads the app's `version:` from
  `pubspec.yaml` and writes the parsed `FLUTTER_BUILD_NAME` /
  `FLUTTER_BUILD_NUMBER` into `Generated.xcconfig` (`1.2.3+4` →
  `1.2.3` / `4`). Previously they were hardcoded to `1.0.0` / `1`
  unless explicitly passed via `--build-name` / `--build-number`,
  which broke `package_info_plus` and any code reading
  `CFBundleShortVersionString` / `CFBundleVersion`. Resolution
  order now matches iOS via `xcode_backend.dart`: CLI flag →
  `project.manifest.buildName` / `buildNumber` → canonical
  default.
- `FLTAssetsPath` is now baked into the generated `Info.plist` so
  Flutter's plugin asset lookup (`Asset` / `lookupKey(forAsset:)`)
  resolves correctly on a real Apple TV — previously only worked
  on the simulator.
- Device builds now pass `-allowProvisioningUpdates` to xcodebuild
  so the first build on a fresh team / device can refresh
  provisioning profiles itself instead of failing.
- Tvos build skips the Dart native-assets target so an app that
  transitively pulls in an FFI / native-assets plugin (e.g.
  `path_provider_foundation`, `package_info_plus`) no longer
  fails with `Target native_assets required define SdkRoot` on
  first build (issue #3).

### Documentation
- README's plugin-porting section is now a 4-line pointer to
  `doc/port-plugin.md`. The platform-key paragraph also points
  at the published
  [`fluttertv/plugins`](https://github.com/fluttertv/plugins) repo
  and the
  [`fluttertv.dev`](https://pub.dev/publishers/fluttertv.dev/packages)
  verified publisher in place of the older "FlutterTV-curated
  index being assembled and will be published soon" wording.
- `doc/` index gains "Porting an existing plugin" under "Plugin
  development".

### Engine
- Updated to Flutter **3.44.0** (`559ffa3f75e7402d65a8def9c28389a9b2e6fe42`).
- Updated `bin/internal/engine.version` to `v1.0.0-flutter3.44.0`.
- Bumped `packages/flutter_tvos` to `1.0.5`.

## [1.0.1] — 2026-05-20

Patch release updating the pinned Flutter SDK and tvOS engine artifacts to Flutter 3.41.9.

### Changed
- Updated `bin/internal/flutter.version` to Flutter `00b0c91f06209d9e4a41f71b7a512d6eb3b9c694`.
- Updated `bin/internal/engine.version` to `v1.0.0-flutter3.41.9`.
- Published matching tvOS engine artifacts for debug, profile, release, simulator, and host tooling.

## [1.0.0] — 2026-04-15

First public release. Targets Flutter 3.41.4.

### Highlights
- **RCU (Remote Control Unit) Support**: Full integration with the Apple TV Siri Remote, including directional pad (D-pad) focus manipulation and enter/select interactions.
- **Native TextField Implementation**: Deep integration with the tvOS on-screen keyboard, allowing users to interact with Flutter `TextField` widgets identically to native tvOS text inputs.
- **Flutter DevTools Integration**: Full support for Flutter DevTools, Observatory, profiling, and debugging across both simulator and physical devices.

### Commands

Ten commands are available in this release:

| Command | Description |
|---------|-------------|
| `build tvos` | Build an IPA or app bundle for tvOS device or simulator |
| `run` | Build, install, and launch on a simulator or device with hot reload |
| `create` | Scaffold a new tvOS app or plugin |
| `clean` | Delete build artefacts |
| `devices` | List connected Apple TV devices and running simulators |
| `doctor` | Check that the toolchain is configured correctly |
| `attach` | Attach to an already-running Flutter app for debugging |
| `drive` | Run integration tests via flutter_driver |
| `test` | Run unit tests |
| `precache` | Pre-download engine artifacts |

### Simulator Support

- Debug (JIT) builds targeting `appletvsimulator` SDK
- Hot reload and hot restart over the VM service
- Simulator listed and targeted by device ID via `flutter-tvos devices` and `flutter-tvos run -d <id>`

### Physical Device Deployment

- Deployment to physical Apple TV hardware via `xcrun devicectl`
- Release and profile (AOT) builds targeting `appletvos` SDK
- Three-tier code signing resolution: environment variable → embedded `.pbxproj` setting → keychain lookup

### AOT Compilation

- Release builds use `gen_snapshot` to produce ahead-of-time compiled binaries
- Profile builds include observatory/DevTools hooks without JIT overhead

### Plugin Support

- Native Swift plugins via CocoaPods integration
- Plugin template: `flutter-tvos create --template=plugin`
- Plugins declare a `tvos` platform entry in their `pubspec.yaml`

### `flutter_tvos` Platform Package

A companion Dart/Swift package providing:

- `TvOSInfo` — device model, OS version, and screen size queries
- Device detection helpers (physical vs. simulator)
- tvOS capability queries (focus engine availability, game controller presence)

### Tests

74 unit tests covering command parsing, artifact resolution, build configuration, code signing logic, and device discovery. All tests use Flutter's standard test infrastructure and run without a connected device.

### Known Limitations

- tvOS Simulator only supports debug (JIT) mode; profile/release simulator builds are not available (Apple restriction)
- Metal is the only supported rendering backend; OpenGL is not present on tvOS
- macOS host and Xcode 15 or later are required

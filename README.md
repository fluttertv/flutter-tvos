<p align="center">
  <img src="doc/assets/flutter-tvos-logo.png" width="340" alt="flutter-tvos">
</p>

<h1 align="center">flutter-tvos</h1>

<p align="center">
  Build and run Flutter apps on <strong>Apple TV</strong>.<br>
  Same commands, same hot reload, same DevTools — targeting tvOS instead of iOS.
</p>

<p align="center">
  <a href="https://github.com/fluttertv/flutter-tvos/releases/latest"><img src="https://img.shields.io/github/v/release/fluttertv/flutter-tvos?label=release&color=54C5F8" alt="Latest release"></a>
  <a href="https://github.com/fluttertv/flutter-tvos/actions/workflows/test.yml"><img src="https://github.com/fluttertv/flutter-tvos/actions/workflows/test.yml/badge.svg?branch=dev" alt="Test"></a>
  <a href="https://pub.dev/packages/flutter_tvos"><img src="https://img.shields.io/pub/v/flutter_tvos?label=flutter_tvos" alt="flutter_tvos on pub.dev"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/fluttertv/flutter-tvos" alt="License"></a>
</p>

<p align="center">
  <a href="https://fluttertv.dev">fluttertv.dev</a> ·
  <a href="doc/get-started.md">Getting started</a> ·
  <a href="doc/commands.md">Commands</a> ·
  <a href="https://github.com/fluttertv/plugins">Plugins</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://github.com/fluttertv/flutter-tvos/discussions">Discussions</a>
</p>

`flutter-tvos` is a drop-in CLI companion to the Flutter SDK. The Flutter SDK
itself is never patched: tvOS support lives in a pre-built engine and in this
CLI, the same way flutter-tizen and flutter-elinux work.

> **macOS only.** Xcode is required.

## Versions

Every release pins one Flutter SDK and the matching tvOS engine together, and
the tag names both: `v<flutter>-tvos.<cli>`, so `v3.50.4-tvos.1.14.0` is
flutter-tvos 1.14.0 on Flutter 3.50.4. The release badge above is the current
one. `flutter-tvos versions` lists every line that is still supported, and
`flutter-tvos use <version>` switches between them.

The engine artifacts are published unsigned — `flutter-tvos` signs the engine
on your machine with your own `Apple Distribution` certificate on every device
build, which is what Apple's ITMS-91065 check requires. See
[Code signing](#code-signing). Their release tag is the engine commit that built
them rather than a Flutter version: a version-shaped tag went stale as soon as
one patch set was reused across Flutter releases, and a SHA names what was
actually built.

## Installation

```sh
git clone https://github.com/fluttertv/flutter-tvos.git
cd flutter-tvos
export PATH="$PATH:$PWD/bin"
flutter-tvos precache
flutter-tvos doctor
```

See [Getting started](doc/get-started.md) for the full setup guide.

## Usage

`flutter-tvos` substitutes the original [`flutter`](https://docs.flutter.dev/reference/flutter-cli) CLI command.

```sh
# Check the installed tooling and list all connected devices.
flutter-tvos doctor -v
flutter-tvos devices

# Create a new app project.
flutter-tvos create my_tv_app
cd my_tv_app

# Build and run on a tvOS Simulator.
flutter-tvos run -d <simulator_id>

# Build and run on a physical Apple TV in release mode.
flutter-tvos run -d <device_id> --release
```

- See [Supported commands](doc/commands.md) for all available commands and usage examples.
- See [Getting started](doc/get-started.md) to create your first app and try **hot reload**.
- To **update** flutter-tvos to the latest released version, run `flutter-tvos upgrade` (use `flutter-tvos upgrade --verify-only` to just check).
- To use a **different Flutter version**, run `flutter-tvos versions` to see what is supported and `flutter-tvos use <version>` to switch. Each version is its own release line, pinning the Flutter SDK and the matching tvOS engine together.

## Platform identity & limitations

flutter-tvos treats tvOS as its **own platform** at both the build and runtime layers. Read this section before adding dependencies to an existing iOS codebase — the separation has real consequences for plugins and cross-platform apps.

### Runtime identity

On a tvOS build, the Dart VM reports:

| API | Value on tvOS | Value on iOS |
|---|---|---|
| `Platform.operatingSystem` | `"tvos"` | `"ios"` |
| `Platform.isIOS` | **`true`** | `true` |
| `Platform.isTvOS` | `true` | `false` |
| `defaultTargetPlatform` | `TargetPlatform.iOS` | `TargetPlatform.iOS` |

**`Platform.isIOS` is `true` on tvOS.** Apple TV runs the same Darwin kernel, UIKit, Metal, and Foundation as iPhone and iPad — it's part of the iOS family. Standard Flutter widgets that branch on `Platform.isIOS` or `defaultTargetPlatform` already render correctly on Apple TV: Cupertino styling, SF font, and iOS-style page transitions all work out of the box, with no Flutter framework changes required.

The Flutter framework that flutter-tvos uses is unmodified. tvOS identity is contributed entirely by the Dart VM in our engine build and by the `flutter-tvos` CLI itself.

### Plugin platform key

A Flutter plugin advertises which platforms it supports under `flutter.plugin.platforms` in its `pubspec.yaml`. Plugins target tvOS by adding a `tvos:` entry there:

```yaml
flutter:
  plugin:
    platforms:
      tvos:
        pluginClass: MyPlugin
```

A tvOS build only loads plugins that declare this key. Plugins targeting only `ios:` are not picked up — Apple TV needs different native code in many cases (no WebKit, no haptics, no clipboard, no camera, focus-engine input instead of touch), so the safe default is to require explicit opt-in.

In practice each plugin with native code ships an extra federated package (e.g. `url_launcher` → `url_launcher_tvos`) that adds the tvOS implementation. The same model is used by `flutter-tizen`, and `flutter-elinux`.

A FlutterTV-curated index of ported plugins is at [github.com/fluttertv/plugins](https://github.com/fluttertv/plugins) (also on pub.dev under the [`fluttertv.dev`](https://pub.dev/publishers/fluttertv.dev/packages) publisher). If a plugin you need isn't there, `flutter-tvos plugin port` scaffolds a federated `*_tvos` package from any iOS or macOS plugin — see [Porting an existing plugin](doc/port-plugin.md).

**Dependency management.** Newly created tvOS apps use **Swift Package Manager** by default: the build generates a `FlutterGeneratedPluginSwiftPackage` that vends the engine plus every plugin shipping a `tvos/Package.swift`, and wires it into the Xcode project. **CocoaPods still works** — a plugin that ships only a podspec is resolved through the Podfile, and the two coexist (a plugin with a `Package.swift` is owned by SPM and skipped by CocoaPods). Plugins produced by `flutter-tvos plugin port` ship both, so they work either way.

### Writing cross-platform apps (iOS + Android + tvOS)

If your app already targets iOS/Android and you're adding tvOS support, keep these patterns in mind:

**1. Don't rely on `Platform.isIOS` alone for "phone/tablet iOS" logic.** It's also `true` on Apple TV. Refine with `Platform.isTvOS`:

```dart
// ❌ Will run on Apple TV too
if (Platform.isIOS) {
  showTouchGestureHint();
}

// ✅ Only iPhone / iPad
if (Platform.isIOS && !Platform.isTvOS) {
  showTouchGestureHint();
}
```

**2. Exclude tvOS from iOS-only code paths** when iOS-specific behavior makes no sense on a TV (touch gestures, haptics, status-bar tweaks, keyboard dismissal, clipboard, web views, camera, etc.):

```dart
import 'package:flutter_tvos/flutter_tvos.dart';

if (FlutterTvosPlatform.isIos) {                  // iPhone / iPad only (NOT tvOS)
  // Use iPhone-specific plugin
}

if (FlutterTvosPlatform.isTvos) {                 // Apple TV only
  // 10-foot UI, focus-based navigation, D-pad
}

if (FlutterTvosPlatform.isAppleMobile) {          // iPhone, iPad, OR Apple TV
  // Any iOS-family OS (UIKit + Foundation present)
}
```

**3. Build focus-first on tvOS.** Apple TV has no touch — users navigate with the Siri Remote via the system focus engine. Apply `Focus` / `FocusableActionDetector` widgets and design for D-pad traversal. With VoiceOver on, its cursor follows Flutter's focus. For a swipe to move Flutter's focus as well, see [Flutter's focus under a screen reader](packages/flutter_tvos/README.md#flutters-focus-under-a-screen-reader).

**4. Plugin dependencies:** if your iOS app uses `url_launcher`, `shared_preferences`, `path_provider`, etc., each one needs a tvOS federated package (`url_launcher_tvos`, `shared_preferences_tvos`, …) or your tvOS build will compile but calls will throw `MissingPluginException` at runtime. Before porting, audit your `pubspec.yaml` for plugins with native iOS code and check whether a `_tvos` variant exists.

**5. `ios/` and `tvos/` directories are independent.** Running `flutter-tvos create` scaffolds a separate `tvos/` project sibling to `ios/`. They have their own Podfile, their own Info.plist, their own AppDelegate. Do not symlink or share them — the build settings diverge (tvOS SDK, UIKit-without-WebKit, no haptics/clipboard/status bar, etc.).

**6. Conditional imports** in pure-Dart packages — use `dart.library.io` guards if you publish a package that should behave differently on tvOS:

```dart
import 'package:my_package/io_stub.dart'
    if (dart.library.io) 'package:my_package/io_impl.dart';
```

Then inside `io_impl.dart`, branch on `Platform.isTvOS` vs `Platform.isIOS`.

### Known limitations

- **No touch gestures.** All input is Siri Remote (focus-based) or MFi game controller. Touch-only widgets (`GestureDetector`, `Dismissible`, swipe-to-reveal) don't fire on Apple TV. Build with `Focus` / `FocusableActionDetector` / `Shortcuts` instead.
- **Text input goes through the tvOS virtual keyboard.** `TextField` works on Apple TV: focusing it brings up the full-screen system keyboard view controller. Hardware keyboards paired over Bluetooth also work. `TextField.autofocus` is supported but participates in the focus engine — it competes with other focusables and isn't always the first focus on screen.
- **No WebKit / `webview_flutter`.** tvOS does not ship WebKit. Plugins depending on `WKWebView` will not compile for Apple TV.
- **No haptics, clipboard, or status bar.** `HapticFeedback.*`, `Clipboard.*`, and `SystemChrome.setSystemUIOverlayStyle` are no-ops on tvOS.
- **No `fork()`.** Apple TV disallows `fork()` entirely. Some background-work libraries are affected; Perfetto's daemonize path is already patched in our engine build.
- **On-device debug needs a debugger attached.** Debug (JIT) works on a physical Apple TV — `flutter-tvos run -d <appletv> --debug` gives you hot reload, hot restart, and DevTools over the network (the bundled tvOS debug engine artifact ships the `NOTIFY_DEBUGGER_ABOUT_RX_PAGES` hook lldb's attach needs). No extra flag is needed; see [Debugging on a physical Apple TV](doc/debug-app.md#debugging-on-a-physical-apple-tv). Because Apple TV is wireless-only the attach is slower than USB iOS; the **simulator remains the fast-iteration path** for debug. Release/profile on device run AOT and need no debugger.
- **Metal-only rendering.** No OpenGL backend. Apps relying on GL-specific platform views will not work.

## Code signing

Apple treats Flutter as a "commonly used third-party SDK", and rejects any
submission whose engine did not already carry a signature when the build
embedded it (**ITMS-91065**, *"Missing signature"*). Signing the copy inside the
app is not enough, and neither is the signature `xcodebuild -exportArchive`
applies. The engine artifacts published here are deliberately unsigned — a
public project should not stamp one maintainer's identity onto every download —
so **`flutter-tvos` signs the engine on your machine instead**, with your own
certificate, on every device build.

**Usually there is nothing to do.** The CLI signs with your `Apple Distribution`
certificate — the one you already need in order to upload to TestFlight at all —
using `--timestamp --options runtime`, and skips the work on later builds.
Simulator builds never need it.

```sh
security find-identity -v -p codesigning | grep "Apple Distribution"
```

`Developer ID Application` also satisfies the check — it is what flutter.dev
signs its own engine with — but flutter-tvos does not use it: only a team's
Account Holder can create one, and no tvOS developer needs one otherwise. A
*development* certificate is deliberately not used either; it is not known to
satisfy the check.

Nothing listed at all? Create an Apple Distribution certificate in Xcode
(**Settings → Accounts → Manage Certificates**) or at
[developer.apple.com → Certificates](https://developer.apple.com/account/resources/certificates).

Without a certificate the build still succeeds and warns you; the app runs
locally and on internal TestFlight, then fails external Beta App Review. That
late failure is the whole reason this is automated.

| Variable | Effect |
|---|---|
| `TVOS_ENGINE_SIGNING_IDENTITY` | Use a specific identity (SHA-1 hash, or a name that matches exactly one certificate). |
| `TVOS_ENGINE_SKIP_SIGNING=1` | Skip signing entirely, warning included. |

A caution about testing: upload, `altool --validate-app`, App Store Connect
processing to `VALID`, and internal TestFlight **all succeed** with an unsigned
engine. Only pushing a build to an external TestFlight group exercises this
check, so that is the only way to confirm a submission is really clean.

### Provisioning on a machine with no Xcode account

A device build passes `-allowProvisioningUpdates` so Xcode can create or refresh
the provisioning profile. On its own that only works through a signed-in Xcode
account — on CI, or on a machine that only holds an API key, xcodebuild cannot
fetch the profile and quietly settles for a cached **wildcard** one. Any app
with an entitlement then fails with a message naming the capability the
wildcard lacks rather than the credential that is actually missing:

```
error: Provisioning profile "tvOS Team Provisioning Profile: *"
doesn't include the Game Center capability.
```

Set all three of these and the key is forwarded to xcodebuild instead:

| Variable | Effect |
|---|---|
| `APP_STORE_CONNECT_KEY_PATH` | Path to the `.p8` private key. `~` is expanded. |
| `APP_STORE_CONNECT_KEY_ID` | The key's id, e.g. `ABC1234567`. |
| `APP_STORE_CONNECT_ISSUER_ID` | The issuer id (a UUID). Note this one has no `KEY_`. |

```sh
export APP_STORE_CONNECT_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_ABC1234567.p8
export APP_STORE_CONNECT_KEY_ID=ABC1234567
export APP_STORE_CONNECT_ISSUER_ID=00000000-1111-2222-3333-444444444444
```

xcodebuild requires all three or none, so a partial set is not forwarded — but
it is reported, as is an empty value (how an undefined CI secret arrives) and a
key path that does not exist. Set none of them and nothing changes: a machine
with a working Xcode account behaves exactly as before.

The `.p8` contents never pass through the CLI; only the path is read, and
xcodebuild opens the file itself. The path, key id and issuer id are not secret
and do appear in build output.

## Add tvOS support to an existing plugin

If a plugin already implements iOS or macOS, `flutter-tvos plugin port`
scaffolds a federated `<plugin>_tvos` sibling package from it — the source
plugin is never modified.

```sh
flutter-tvos plugin port --from-pub url_launcher_ios --output url_launcher_tvos
```

See [Porting an existing plugin](doc/port-plugin.md) for the full flag
reference, what the transformer does and doesn't do, and how to read the
generated `PORTING_REPORT.md`. The [`fluttertv/plugins`](https://github.com/fluttertv/plugins)
repo holds 25 ported packages, useful as worked examples.

## Docs

#### App development

- [Getting started](doc/get-started.md)
- [Supported commands](doc/commands.md)
- [Debugging apps](doc/debug-app.md)
- [Publishing to the App Store](doc/publish-app.md)

#### Plugin development

- [Writing a tvOS plugin](doc/develop-plugin.md)
- [Porting an existing plugin](doc/port-plugin.md)

#### Project internals

- [Architecture](doc/architecture.md)

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for details.

```sh
# Run tests
flutter/bin/dart test test/
```

## License

BSD 3-Clause — see [LICENSE](LICENSE).

This project incorporates code from Flutter and flutter-tizen (both BSD 3-Clause).  
See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for full attribution.

---

_flutter-tvos is an independent community project and is not affiliated with, endorsed by, or sponsored by Google LLC or Apple Inc. Flutter is a trademark of Google LLC. Apple TV and tvOS are trademarks of Apple Inc._

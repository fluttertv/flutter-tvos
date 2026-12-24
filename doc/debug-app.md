# Debugging a Flutter tvOS App

This guide covers how to debug a Flutter tvOS app using VS Code, Flutter DevTools, and platform log streams.

## Debugging in VS Code

`flutter-tvos` uses an **attach** workflow rather than a launch workflow. You start the app from the terminal first, and then VS Code attaches to the running Dart VM.

### 1. Start the app from the terminal

Boot a tvOS simulator (or connect a physical Apple TV), then run:

```bash
flutter-tvos run -d <simulator_id>
```

Replace `<simulator_id>` with the device identifier shown by `flutter-tvos devices`. Once the app is running, the CLI prints a line similar to:

```
A Dart VM Service on Apple TV Simulator is available at:
http://127.0.0.1:56789/xxxxx=/
```

Keep this terminal open. The CLI also writes a `.vscode/launch.json` file into your project automatically (via `vscode_helper.dart`), so no manual configuration is required.

### 2. Attach VS Code to the running app

1. Open your project folder in VS Code.
2. Open the **Run and Debug** panel (`Cmd+Shift+D`).
3. Select the **Dart: Attach to Flutter Process** configuration from the dropdown (it is pre-populated in the generated `.vscode/launch.json`).
4. Click the green **Start Debugging** button (or press `F5`).
5. VS Code connects to the VM Service URL and the debugger becomes active.

You can now set breakpoints, inspect variables, step through code, and use the VS Code debug console — all without restarting the app.

### Hot reload and hot restart

While the app is running:

| Action | Terminal | VS Code |
|---|---|---|
| Hot reload | Press `r` | Click the lightning bolt icon or press `Ctrl+F5` |
| Hot restart | Press `R` | Click the circular arrow icon |
| Quit | Press `q` | Stop the debug session |

Hot reload injects updated Dart code without losing state. Hot restart restarts the Dart VM and resets state.

## Debugging on a physical Apple TV

Debug mode works on a real Apple TV as well, with hot reload, hot restart and DevTools:

```bash
flutter-tvos run -d <device_id>
```

- **Same network.** The Mac and the Apple TV have to be on the same network, and your terminal needs Local Network permission (**System Settings ▸ Privacy & Security ▸ Local Network**). When the tool cannot reach the app within 10 seconds it says so, and keeps trying.
- **Starting takes longer** than on a simulator, often more than a minute. Debug mode needs a debugger attached, and the tool attaches it over the network.
- **After a tvOS update** Xcode has to prepare debugger support for the device first. The tool says so when it is missing and, from Xcode 16.3 on, names the command that prepares it.
- **Connect to the address on your Mac.** The app's Dart VM Service answers requests sent to the Apple TV's own address with a 403. The tool therefore relays a port on your Mac to the TV and prints that address, `http://127.0.0.1:<port>/<token>=/`. VS Code and DevTools use it as they do for a simulator. It works until `flutter-tvos run` ends.
- **Attaching from another terminal** needs no address: `flutter-tvos attach -d <device_id>` finds the app on the network and relays a port of its own to it. Add `--profile` for a profile build. `--debug-url` takes the address `run` prints and also the app's address on the Apple TV. The search goes by what running apps announce, not by the device. If another Flutter app is running on the network, name yours with `--app-id <bundle_id>`, or its port with `--device-vmservice-port`.
- **A profile build you start yourself** listens on the Apple TV only, where the tool cannot reach it. Start it with `--vm-service-host=0.0.0.0` to attach to it. For [`devicectl`](#physical-apple-tv) that is an argument after the bundle identifier.

Add `--disable-service-origin-check` only when something has to connect to the Apple TV's own address, such as a debugger on another computer. The tool then prints that address too. The option switches off the service's check of where a request comes from and keeps the token in the address. It cannot be combined with `--disable-service-auth-codes`. A debugger on another computer needs `--no-dds` as well: without it the service sends the debugger on to an address that only your Mac can open.

> **Note:** a debug or profile build listens on your local network while it runs, and whoever has the token can control the app. The app also announces the token over Bonjour, which is how `attach` finds it. So debug only on a network you trust.

## Opening DevTools in the Browser

Flutter DevTools provides a suite of performance and inspection tools including the widget inspector, memory profiler, and CPU profiler.

### From the terminal

While `flutter-tvos run` is active, press `v` in the terminal. The CLI opens DevTools in your default browser automatically.

Alternatively, copy the DevTools URL printed in the terminal output:

```
Flutter DevTools, a Flutter debugger and profiler, on Apple TV Simulator is available at:
http://127.0.0.1:9100/?uri=http%3A%2F%2F127.0.0.1%3A56789%2Fxxxxx%3D%2F
```

Paste this URL into any browser to open DevTools manually.

### Profiling mode

For realistic performance measurements, launch in profile mode on a physical Apple TV:

```bash
flutter-tvos run -d <device_id> --profile
```

Profile mode uses AOT compilation and retains the DevTools timeline for performance profiling. Use it to measure frame rendering time and identify jank.

> **Note:** Profile mode requires a physical device. Simulator builds only support debug (JIT) mode.

## Reading Platform Logs

Dart `print()` output and Flutter framework logs appear in the terminal where `flutter-tvos run` is active. For lower-level platform messages — including Metal errors, Xcode runtime warnings, and native plugin output — read the platform log stream directly.

### tvOS Simulator

```bash
xcrun simctl spawn <simulator_id> log stream --predicate 'process == "Runner"'
```

To include more context (subsystem, category):

```bash
xcrun simctl spawn <simulator_id> log stream \
  --predicate 'process == "Runner"' \
  --style compact \
  --level debug
```

### Physical Apple TV

```bash
xcrun devicectl device process launch --console \
  --device <device_id> \
  com.example.myApp
```

`<device_id>` is the UUID shown by `xcrun devicectl list devices`. The `--console` flag attaches stdout/stderr to your terminal session.

> **Note:** standalone launches like this only work for **profile and release**
> builds. A debug build launched outside `flutter-tvos run` cannot start its
> engine (the debug engine requires an attached debugger) — plugin
> registration is skipped and a `[GeneratedPluginRegistrant]` message
> explaining this appears in the console.

## Other Resources

- [Flutter debugging documentation](https://docs.flutter.dev/testing/debugging) — core Dart and Flutter debugging concepts that apply equally to tvOS.
- [Flutter DevTools documentation](https://docs.flutter.dev/tools/devtools/overview) — full reference for all DevTools panels.
- [Dart VM Service protocol](https://github.com/dart-lang/sdk/blob/main/runtime/vm/service/service.md) — low-level VM service API used by the attach workflow.

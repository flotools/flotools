# Flo Tools contributor guide

Flo Tools is a Swift 6 menu bar app for macOS 13+. It uses Accessibility (AX) to control Pro Tools and VoiceOver to read the cursor and speak results. Run commands from the directory containing `Package.swift`.

## Start here

- Check `git status -sb`. Work on `dev` only. Leave unrelated changes, other worktrees and the retired Keyboard Maestro (KM) branch `km` alone. Do not push, tag or publish without explicit approval.
- `README.md` covers user setup and expected behavior. Find shortcuts in `COMMANDS.md`, then search `Sources/FloFeatures/` for the name or ID. `plan.md` explains architecture (§§2–6), tradeoffs (§8) and intentional behavior changes (§9). Update it in the same commit as a design change. Update this map if the layout changes.

## Rules that must not change

- Swift is authoritative. For ported behavior, consult `PORTING.md`, `reference/macros/INDEX.md` and the original macro. Keep the KM export frozen, KM IDs out of app code and Flo Mouse out of this project. Preserve JXA speech unless a change is justified and tested. Record intentional key or window changes in `plan.md` §9.
- In the app, use AX for Pro Tools controls, the existing input APIs for keys and mouse, and direct Apple events for VoiceOver. No System Events or AppleScript source at runtime. No telemetry. Ask before adding network access or resetting permissions. Keep entitlements minimal and the hardened runtime enabled.
- Implement shared command patterns once, parameterized. When the same logic appears a second time, move it into one shared function. Do not run one command from another. Keep one implementation per concept, without compatibility paths, speculative abstractions or protocols just for mocks.

## Where to change code

Dependencies point down this list. A target can use any lower layer, never the reverse. See `Package.swift` for exact dependencies. Only `FloTools` links Sparkle.

| Target under `Sources/` | Responsibility and starting points |
|---|---|
| `FloTools` | `AppDelegate` wires the engine, lifecycle, menu, permissions and diagnostics. `ActiveCommandsWindow`, `PreferencesPanel`, `LoginItem` and `Updater` own app UI and integration. |
| `FloFeatures` | Command declarations and behavior by feature. `FloFeatures.sections` groups commands for documentation; `all` flattens them for `makeEngine`. `Lifecycle` handles app/window events, suspension and watch cleanup. On Pro Tools quit, cancel work before resetting `SessionState`. |
| `FloEngine` | `ContextMonitor` in `Context.swift` tracks the front app/window. `Engine` registers keys, resolves `Scope`, handles tap/hold/repeat and serializes `CommandRun`s. `Watches` runs monitors outside the queue. `PreferencesStore` persists preferences in `com.chikim.FloTools`. |
| `FloProTools` | Turn AX paths into named windows, tracks and controls here. `ProToolsWindowKind` classifies each title once. `InspectorTarget` matches the cursor to a track. `ProToolsKeyCapture` checks menus and typing. `ProToolsUpdate` waits for observable changes. |
| `FloSystem` | Generic macOS APIs: `AXElement` in `AX.swift`, `VoiceOver`, `HotKeyCenter` in `HotKeys.swift`, synthetic input, observers, sounds, `Log` and `FloError`. No command or Pro Tools knowledge. |

Keep Swift 6 strict concurrency. UI and engine state belong to `MainActor`, AX reads to `AccessibilityActor`, speech and cursor reads to `VoiceOverActor`. Command bodies are normally nonisolated, async and throwing. Pass dependencies explicitly. Keep mutable state with its owner and avoid blocking the main actor.

## Add or change a command

1. Find a sibling in the feature folder. For example, follow `inspector.speakToggleSolo` in `Inspector/Inspector.swift` through the shared `toggle` function. Extend the family rather than copying its implementation.
2. Declare a stable lower-camel `group.command` ID, display name, one or two user-facing summary sentences, scope, triggers (`.key("Ctrl+2")` or `.statusMenu`) and action. Use a body, `tap:` and `hold:` with the right done sound, or `Command.repeatingWhileHeld`. Include new command groups in `FloFeatures.sections`.
3. Use `run.inspectorTrack(in:)` for the track accepted at key-down. Use `try await run.passThrough()` when Pro Tools must receive the original hotkey. Read back the result with `ProToolsUpdate` rather than a fixed sleep. An unchanged value at timeout is possible; verify the intended effect before announcing success.
4. For preferences, trace `Preferences` and `PreferencesStore` → `PreferencesPanel` → `FloFeatures.apply` for engine settings. Test defaults, invalid values and persistence. Keep session-only data in `SessionState`, not defaults.
5. Add deterministic tests under `Tests/FloToolsTests/` for wording, behavior and failure cases. For a bug, reproduce it first and add a regression test where possible. Never weaken an assertion or regenerate a baseline to hide a failure.

## Trace a bug

Choose Turn On Log, reproduce once, then Turn Off Log with the affected Pro Tools window in front. This appends its AX tree when available and reveals the file in `~/Library/Logs/Flo Tools/`. Check the header, then follow one invocation ID from routing to completion. Logs can contain session and track names, titles and speech. Review before sharing.

- No key event: check Flo Tools Enabled, VoiceOver, the Pro Tools Keyboard Shortcuts window (even behind another window), front process, permissions, competing KM macros and US ANSI key positions. Inspect `ContextMonitor`, `Engine.updateHotKeys` and `HotKeyCenter`.
- Wrong command or pass-through: trace `Engine.candidates` and `admit`. Precedence is `.trackUnderVoiceOverCursor` in Mix/Edit, then `.windows`, then `.anyProToolsWindow`. Overlapping ties are invalid. There is no Inspector mode. Off a track name, try the next candidate or forward the key. During a track check, a menu, text field or failed capture check sends the key straight to Pro Tools. See `TrackUnderCursorTests.swift` and `KeyCaptureTests.swift`.
- Wrong action or dropped run: hold time starts at key-down (default 200 ms); earlier release runs the tap. Check `Engine.invalidReason` for stale input, suspension, process or window changes. Two windows can share a title. Active Commands uses direct execution, so it does not prove hotkey routing.
- Missing control or wrong value: first confirm the Mac is unlocked. Pro Tools may expose no AX windows while the screen is locked. Then check `README.md` setup, especially visible controls, track height and both Mix and Edit windows. Compare the logged AX path with the tree. Use `AXElement.required` for mandatory lookups so failures include a bounded subtree. A failed read is not an off state.
- Stale monitor: trace its start and stop in `Watches` and `Lifecycle`. Check which window owns the watch and when it refreshes AX elements. Do not put polling loops on the serial command queue.
- Wrong speech: compare the action's result with the VoiceOver request. Throw `FloError`; `SpokenError` owns failure wording. Cancellation is silent. Use `Log` only, preserve invocation IDs and log each failure once with context. Never log unused keys, clipboard contents, hardware identifiers or the user's name. See `plan.md` §4.

## Verify changes

- Run `swift build` and `swift test`. For focused checks use `swift test --filter TrackUnderCursorTests`, for example. Review the whole diff, including generated files. State what passed, what failed and what remains untested.
- For intentional command changes run `FLO_WRITE_BASELINES=1 swift test --filter 'KeymapTests|CommandReferenceTests'`, inspect `Tests/Baselines/Keymap.txt`, `Routing.txt` and `COMMANDS.md`, then rerun without the flag. Never edit generated files by hand.
- Write short comments explaining why. In prose files, use one line per paragraph or list item, no manual wrapping or bold/italic emphasis.

## Live testing with approval

Use the same Apple Development identity each time. Permissions depend on signing. Test only the installed `/Applications` copy, never `build/` or a Developer ID release. Stage the copy before stopping the running app:

```sh
scripts/build-app.sh &&
  rm -rf '/Applications/Flo Tools.new.app' &&
  ditto 'build/Flo Tools.app' '/Applications/Flo Tools.new.app' &&
  { pkill -x FloTools || true; } &&
  rm -rf '/Applications/Flo Tools.app' &&
  mv '/Applications/Flo Tools.new.app' '/Applications/Flo Tools.app' &&
  open '/Applications/Flo Tools.app'
```

- If Launch on Login is enabled, verify `Program` in `~/Library/LaunchAgents/com.chikim.FloTools.plist` points to `/Applications/Flo Tools.app/Contents/MacOS/FloTools`. If wrong, toggle it from the installed copy.
- Keep Keyboard Maestro Engine off. Use `~/Documents/Pro Tools/Demo Sessions/Can't Get Enough Pro Tools Demo/Can't Get Enough Pro Tools Intro Demo.ptx`. Never save it, even a copy. Choose Don't Save on close. Ask before interrupting VoiceOver or closing someone else's session.
- Before sending scripted input, confirm the front process, focused window and target field, especially after dismissing a dialog or chooser. If focus is uncertain, stop. Text intended for a search field can trigger Pro Tools shortcuts instead.
- Use `scripts/vo.sh` for cursor navigation, not Ctrl+Opt+arrows. For scripted Ctrl+2 use `osascript -e 'tell application "System Events" to key code 19 using control down'`. System Events can drop keystrokes, especially plain arrows. Check the diagnostic log for each expected command before retrying. Verify the actual control state and `osascript -e 'tell application "VoiceOver" to return content of last phrase'`.
- Restore changed session state and report anything you could not restore. Report unit tests, scripted live checks and physical keyboard tests separately.

## Releases only

Follow `plan.md` §§6–7. `scripts/build-app.sh --release` requires a clean tracked tree and a Developer ID Application identity via `FLO_SIGN_IDENTITY`. It increments and commits `CFBundleVersion` before building. Do not bump it twice. Prepare one set of release notes for GitHub and the Sparkle feed. The feed is `../flotools.github.io/appcast.xml` on the website's `master` branch. Verify the hosted archive before publishing the feed.

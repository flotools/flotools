# Flo Tools: architecture

This is the design of the native app on `dev`. Paths below are relative to `Sources/` unless they name a repository file. See `README.md` for user setup and `AGENTS.md` for the development and live-test workflow.

## 1. Goal and fixed rules

Flo Tools adds keyboard commands and VoiceOver feedback to Pro Tools without changing Pro Tools itself. The Swift declarations define current behavior. The retired Keyboard Maestro (KM) macros in `reference/macros/` document the old behavior; the app does not interpret them. `PORTING.md` explains the mapping.

The package uses Swift tools 6.0 and targets macOS 13 (`Package.swift`, `Resources/Info.plist`). Keep the boundaries in `AGENTS.md`: use Accessibility (AX) for Pro Tools controls, direct Apple events for VoiceOver, and the shared input APIs for keys and mouse. Preserve keys, scopes and spoken output unless the change is intentional. Record exceptions in section 9 and test them.

## 2. Targets and dependency direction

`Package.swift` declares four libraries and one executable. Each row lists direct dependencies, not just the next layer.

| Target | Owns | Depends on |
|---|---|---|
| `FloSystem` | AX and VoiceOver actors, hotkeys, synthetic input, observers, generic windows, sound, logging, permissions and errors | No package target |
| `FloProTools` | Pro Tools process, window classification, named controls, track queries, cursor matching, key capture and change detection | `FloSystem` |
| `FloEngine` | Command types, scopes, context, routing, execution, watches, preferences and failure wording | `FloSystem`, `FloProTools` |
| `FloFeatures` | Command families, command registry, session state and lifecycle | All three libraries above |
| `FloTools` | App entry point, menus, Active Commands, preferences UI, diagnostics, login and updates | All four libraries and Sparkle |
| `FloToolsTests` | Swift Testing suites and reference generation | All four libraries, not the executable |

The engine uses Pro Tools types directly because scopes name Pro Tools window kinds and a run can carry an Inspector target. Feature code chooses what a command does. The app supplies UI callbacks such as `openPreferences` rather than making a library depend on the executable.

## 3. Command model

### Declaration and installation

`FloEngine/Command.swift` defines the stable `CommandID`, display name, summary, scope, triggers and action. Triggers are hotkeys (`.key("Ctrl+2")` parses a `KeyCombo`) or `.statusMenu`. Feature folders share parameterized Swift functions, not chains of commands. For example, `FloFeatures/Inspector/Inspector.swift` declares Solo through `toggle`.

`FloFeatures.sections` groups commands in documentation order. `all` flattens the same groups; `makeEngine` installs each command. `Engine.install` rejects duplicate IDs and equal-precedence bindings for the same key in overlapping scopes. See `FloFeatures/FloFeatures.swift`, `FloEngine/Scope.swift` and `Tests/FloToolsTests/KeymapTests.swift`.

### From a key press to a command

1. `ContextMonitor` publishes the front process and window (`FloEngine/Context.swift`). `Engine.updateHotKeys` updates the registered combinations. The user's enabled switch and temporary suspensions are separate. `Lifecycle` suspends for VoiceOver being off or the Pro Tools Keyboard Shortcuts window being open. Bringing another window forward does not by itself prove that Keyboard Shortcuts closed.
2. `Engine.handle` checks the system-wide keyboard focus synchronously. If another known process has focus, the press goes there without starting a command. If that AX read fails, routing uses the front app. `dispatch` sends presses through `admit` in arrival order, so a slow cursor check cannot let the next captured press overtake it. Releases update the press immediately. `voidPendingInput` advances a generation, invalidates pending presses, cancels undecided taps and ends track repeats. A stale check cannot act on a new context.
3. `candidates` ranks `.trackUnderVoiceOverCursor` above `.windows` above `.anyProToolsWindow`. All require Pro Tools in front. While the window kind is unknown, `waitsForWindow` withholds keys with an enabled window-specific binding rather than running an any-window action by mistake. It does not buffer them.
4. Only a winning track scope needs the Inspector checks below. Otherwise the highest-ranked candidate runs. `start` records the origin, context and invocation ID. The action determines when a body enters the serial queue.

### Inspector checks at key-down

`FloProTools/InspectorTarget.swift` matches the VoiceOver cursor text and bounds to one uniquely named immediate group in the focused Mix or Edit window. The name must end in a track-type suffix. Both frames must be finite, positive in size and equal. A cursor inside a track control is not enough.

`Engine.admit` checks `ProToolsKeyCapture` after the cursor read. Menu events and pop-up windows cover menus. For typing, the check uses the focused element or a remembered counter field from a selected-text event. A focus change clears the remembered field. This matters when the cursor still identifies the track behind an editor.

| Result | Routing |
|---|---|
| Input became stale during either check | Drop it; do not replay it into the new context. |
| A menu or editor takes input, or the capture check throws | Forward the original key to Pro Tools, even if a track matched. |
| No capture and no valid target (including a cursor error or process mismatch) | Try the next non-track candidate, otherwise forward the key. |
| Valid track and no capture | Keep the target with the run, including repeats. |

`CommandRun.inspectorTrack(in:)` checks the accepted source name before using its strip or finding a unique match in the other window. A run without an accepted target reads the current cursor. Meter watches follow the cursor independently. See `TrackUnderCursorTests.swift`, `InspectorTargetNameTests.swift` and `KeyCaptureTests.swift`.

### Timing, execution and cancellation

- `CommandAction.body` runs once. For `tapOrHold`, the deadline is key-down time plus `holdTime`, not the end of cursor detection. `staysDown` checks release events and samples physical key state at intervals of up to 20 ms. A release during cursor detection selects tap even if detection took longer than the threshold. Otherwise a key still down at the deadline selects hold. `DoneSoundTiming` places the sound before or after the hold or omits it. A non-hotkey run selects tap.
- `repeatingWhileHeld` queues one step immediately. Hotkey repeats use the system delay and interval and await the previous step. Release, cancellation or an unsuccessful step ends the loop. Direct execution runs one step.
- `Engine.enqueue` awaits the previous body, including its asynchronous work. Before starting a hotkey or `fire` event, `invalidReason` rechecks input generation when present, enabled state, suspensions, process and scope. A window-specific run also requires the same window number, not just a matching title.
- `run` from the app is direct and bypasses those queue checks. Active Commands lists commands by window scope, not a live cursor test. Its `run(_:onceBackIn:)` waits up to two seconds for the original process and title, not the window number, before calling `run`. Focus changes can give the returning window a new number.
- `Watches` runs long-lived work outside the serial queue. It indexes active tasks by command ID and tracks unfinished tasks separately. `stopAll` cancels active watches and waits for bodies still ending, including previously stopped watches. `Engine.cancelAll` coordinates cancellation with the command queue. See `FloEngine/Watches.swift` and `CoreTests.swift`.

## 4. System layer

### Isolation and failures

`FloSystem/AX.swift` isolates `AXElement` to `AccessibilityActor`, with explicit nonisolated entry points such as `keyboardFocusProcess()`. `AppDelegate` sets a one-second messaging timeout per AX request, not per traversal. Typed reads distinguish a missing attribute (`.noValue` or `.attributeUnsupported`) from an AX error or an unexpected value type. A failed read is not an off state. `required` throws `FloError.notFound` for a missing control and can log the lookup site. Its default attribute dump covers the element and its children, with a 30,000-character limit and a one-second budget checked between elements.

Menu actions are a narrow exception to normal AX failure handling. The menu-opening path temporarily sets a 0.25-second timeout. It accepts `.cannotComplete` only when a pop-up menu is visible, then restores the default timeout. Do not apply that rule to ordinary presses.

`FloSystem/VoiceOver.swift` sends speech and cursor Apple events with a two-second reply timeout on `VoiceOverActor`. `cursorSnapshot()` reads text and bounds without suspension between requests. This serializes those calls, not the order of unrelated callers. Keeping speech separate from AX and the main actor lets the UI and key releases proceed while a request waits. Command bodies are normally nonisolated `@Sendable` async throwing closures (`FloEngine/Command.swift`).

`FloError` carries the failure across layers. `Engine.enqueue` logs the outcome and asks `FloEngine/SpokenError.swift` for user-facing text. `.incomplete` reports partial progress followed by the cause. Cancellation is silent. A busy Pro Tools, disabled AX access and a VoiceOver failure have different messages.

### Input and window observation

- `HotKeyCenter` in `HotKeys.swift` uses Carbon press and release events. It registers only the requested combinations, adds and removes differences, and registers none without a handler. Registration failures are logged. `KeyNames.swift` supplies the key names.
- `Keyboard` serializes synthetic key pairs from a private event source and targets a process with `postToPid`. It waits 10 ms between down and up. Forwarding does not reproduce physical hold duration or native repeat. `CommandRun.passThrough()` posts the triggering hotkey to the captured process and does nothing for other origins. Posting is not confirmation that the UI changed.
- `Mouse.swift` posts system-wide events. It checks the intended front process because a click can otherwise affect another app. The check and the event are not atomic.
- `FrontWindowObserver.swift` tracks focus, window title, menu and typing notifications. `ContextMonitor` in `FloEngine/Context.swift` publishes a new front process before its title is known. A one-second poll checks for missed app changes and retries window reads while notification coverage is incomplete. `WindowTitleReads` discards an outdated result and requests another read if a change arrived mid-read. See `WindowTitleReadsTests` and `KeyboardFocusTests` in `CoreTests.swift`.

### Diagnostics

`FloSystem/Log.swift` owns both outputs. Warnings and errors go to the unified log under `com.chikim.FloTools`. The opt-in file adds detailed entries. `Log.invocation` is task-local so a run and its child tasks share an ID across actor hops. `Log.skipsDebug` suppresses repetitive debug output. Use `Log` rather than `print` or a second logger.

1. `AppDelegate.toggleLog` starts a timestamped file in `~/Library/Logs/Flo Tools/`. The enabled state survives relaunch. Startup opens the next file synchronously to capture early messages; subsequent entries use a serial file queue. Starts within the same second append to the same path. `DiagnosticHeader.swift` records the environment and app state.
2. Above 20,000,000 bytes, `LogFile` rewrites the file with this launch's header, a notice and the newest complete entries from a 19,000,000-byte tail. This is not a limit on the folder or a hard cap on the finished file.
3. Turn Off Log collects the focused Pro Tools window when available. `FloProTools/WindowTree.swift` uses a ten-second traversal budget, omits track strips and samples the first, last and first selected table rows without repeating column rows. `LogFile` fits Flo Tools crash reports from the logging period under the threshold, truncating if needed, then writes the tree outside that limit. The app reveals the file in Finder.

Home paths are redacted. Crash-report filtering targets specific identifiers, not arbitrary session data. Track names, window titles, session names and speech can be present. Keep logging opt-in; do not add unused keystrokes, clipboard contents or personal identifiers. See `Tests/FloToolsTests/LogTests.swift`.

## 5. Pro Tools layer

`FloProTools` owns the mapping from AX elements to Pro Tools concepts. Start with `ProToolsApp.swift` and `ProToolsWindows.swift` for process and window access, `MixWindow.swift` for strips, `TrackList.swift` and `TrackQuery.swift` for lists and filters, and `EditWindowControl.swift`, `PlugInWindow.swift` or `FadeDialog.swift` for window-specific controls. Feature code chooses the action and what to say.

`ProToolsWindowKind.init(title:)` assigns one kind. Mix, Edit and plug-in prefixes take priority over an embedded AudioSuite marker. Exact dialog matches precede the broader tabbed-setup check. An unmatched title becomes `.other`, distinct from a title not yet read. Extend the classifier and `ProToolsWindowKindTests.swift` together.

`ProToolsUpdate.reading` reads immediately, then waits 10 ms between retries while the value is unchanged. The default limit is 200 ms; `passedKeyTimeout` is 500 ms for posted shortcuts. The action overload reads before and after the action with the same closure. Timeout returns the last value, not proof of success. A command that requires a change must check it.

List Tracks uses two choosers. `FloFeatures/Tracks/TrackLists.swift` resolves the Pro Tools process before opening the first chooser, then lets that chooser return focus to Pro Tools. Before opening the second, `ProToolsApp.waitUntilFront` checks every 50 ms for up to three seconds that the same process is frontmost and has a focused window. Without that handoff, the second chooser could appear without keyboard focus. A timeout stops the command rather than opening an unfocused chooser.

For a multi-track change, follow `FloFeatures/Tracks/TrackStatus.swift`. `resetAll` orders folders last, optionally suspends active groups, checks each result and attempts to restore groups even on failure or cancellation. If suspension was not confirmed, it checks group state before toggling again. A failed batch can leave earlier edits in place; reporting partial progress is not rollback.

## 6. Preferences, lifecycle and state

### Startup and permissions

`FloTools/main.swift` asks older copies to terminate before resuming logging. It allows three seconds, then requests force termination and waits another two seconds. If an older copy remains, the new process exits. Otherwise it starts an accessory app with `AppDelegate`.

`AppDelegate.applicationDidFinishLaunching` restores the enabled switch and starts `Lifecycle` before writing a resumed log header. It handles view installation and login setup, starts the updater and engine, sets up the menu and launches the permission checks asynchronously.

- `askForPermissionsAndAnnounce` checks Automation first. An explicit denial gets a system-voice instruction to allow control of VoiceOver. Otherwise `Lifecycle.announceStartup` skips speech when VoiceOver is off or sends “Flo Tools started.” A failed request gets a communication warning, not a diagnosis of which permission failed.
- The app then checks AX trust and prompts if needed. `waitForAccessibility` refreshes engine context after access is granted. Speech alone does not establish AX access.
- The Permissions menu can reset a refused answer and request access again. `FloSystem/PrivacyPermission.swift` runs `/usr/bin/tccutil reset` with the service and this app's bundle ID. An AppleEvents reset affects every target of this sender. Reset All requires confirmation and relaunches the app. These are user actions, not routine test setup.

### State ownership

| Lifetime | Source and behavior |
|---|---|
| Saved settings | `FloEngine/Preferences.swift` reads UserDefaults. Hold time uses the stored key `doublePressTimeout`, accepts 100–500 ms in 100 ms steps and defaults to 200 ms. The enabled switch defaults on and is separate from the panel's `Preferences` value. |
| Current engine | `FloFeatures.apply` sets the engine's hold time at startup, on Pro Tools launch and after a panel save. Transient suspensions do not change the saved enabled switch. |
| Pro Tools process | `FloFeatures/SessionState.swift` holds the clip mark, plug-in view cursor, gain-reduction peak and MIDI event column. On Pro Tools quit, `Lifecycle` waits for cancelled runs and watches before resetting state. Closing a session without quitting is not this event. |
| Window | `Lifecycle.contextChanged` uses title and window number to detect changes, stops Inspector meter watches on a change from a previous window and fires the default-view command for a new plug-in window. Leaving Pro Tools clears the remembered number, so returning to the same title alone does not count as a change. |
| Clip mark | `FloFeatures/ClipDrag/ClipDrag.swift` records the clip name and Edit window identity. It clears a mark from a different window and resolves the name again rather than reusing a screen point. The result compares Undo labels and can be inconclusive. |

### Installed files

- `FloTools/LoginItem.swift` enables Launch on Login once when the app runs directly from `/Applications` or `~/Applications`. The checkbox reflects the existence of `~/Library/LaunchAgents/com.chikim.FloTools.plist`, not whether macOS actually launched it. The agent names the current executable. Moving the app can leave a stale path.
- `scripts/build-app.sh` bundles `reference/Plug-In Views/`. `AppDelegate` checks the installation flag; `FloFeatures/PlugIns/PlugInView.swift` copies missing files to `~/Library/Application Support/Flo Tools/Plug-In Views/` without overwriting existing ones. Once marked installed, a later launch does not merge new bundled views. The files contain JSON despite their `.txt` extension.

### Updates and release procedure

`FloTools/Updater.swift` starts Sparkle only from an app bundle. Sparkle manages automatic checks and downloads. `PreferencesStore` controls immediate installation of a downloaded update and inclusion of the `beta` channel. Until explicitly set, beta inclusion follows whether `CFBundleShortVersionString` contains `-beta`. Scheduled update reminders use VoiceOver; user-initiated checks skip that reminder. `Resources/Info.plist` sets `SUFeedURL` to `https://flotools.org/appcast.xml` and supplies `SUPublicEDKey`.

The project owner verified that Sparkle updates work. A local update test also confirmed that Sparkle installed build 9 from the versioned folder containing the app and `readme.html`, then relaunched Flo Tools.

Release steps below are operator instructions, not actions performed by the updater. Obtain approval before releasing.

1. Prepare the release notes for GitHub and the feed. Commit the intended display version in `Resources/Info.plist`. Start with a clean tracked tree. Run `FLO_SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh --release`. The script increments and commits `CFBundleVersion` before compiling. Do not increment it manually. If a build fails, check the commit before retrying.
2. For notarization, zip `build/Flo Tools.app` with `ditto -c -k --keepParent`. Submit that temporary zip with `xcrun notarytool submit <zip> --keychain-profile "<profile>" --wait`. After acceptance, staple and validate the app.
3. For distribution, create a folder named `Flo Tools v<version>`. Put the stapled `Flo Tools.app` and a standalone `readme.html` generated from `README.md` inside it. Zip the folder with `ditto -c -k --keepParent` so the archive contains that single top-level folder. Extract a copy and verify the app with `xcrun stapler validate` and `spctl --assess`. Use this distribution zip for the next step, not the notarization submission.
4. Run `.build/artifacts/sparkle/Sparkle/bin/sign_update` on the final zip. Use tag `v<version>` and mark betas as GitHub pre-releases. Verify that the hosted archive matches the signed file before publishing the feed.
5. Update `appcast.xml` on `master` in the separate website checkout `../flotools.github.io`. Match the displayed version, integer build, minimum macOS version, asset URL, length and EdDSA signature. Use `<sparkle:channel>beta</sparkle:channel>` for betas. Keep release notes consistent across GitHub and the feed.

## 7. Tests and tooling

Run `swift build` and `swift test` from the repository root. The tests exercise the libraries, not the signed app, system permissions or a live Pro Tools session. Use `AGENTS.md` for approved live checks and distinguish scripted input from physical keyboard results.

| Question | Start in `Tests/FloToolsTests/` |
|---|---|
| Did a binding or its precedence change? | `KeymapTests.swift` checks `Tests/Baselines/Keymap.txt` and `Routing.txt`. |
| Does the user reference match the commands? | `CommandReferenceTests.swift` checks summaries and renders `COMMANDS.md` from `FloFeatures.sections`. |
| Did a key go to the wrong target? | `ProToolsWindowKindTests.swift`, `TrackUnderCursorTests.swift`, `InspectorTargetNameTests.swift` and `KeyCaptureTests.swift`. |
| Did execution, timing or state change? | `CoreTests.swift` covers the queue, cancellation, watches, preferences, AX reads and error text. `ProToolsUpdateTests.swift` checks read-back behavior. |
| Is a feature wrong? | Start with `EditWindowTests.swift`, `DSPModeTests.swift`, `TrackMovementTests.swift`, `NewTracksAnnouncementsTests.swift`, `PlugInTests.swift` or `LogTests.swift`. |

For an intentional change, run `FLO_WRITE_BASELINES=1 swift test --filter 'KeymapTests|CommandReferenceTests'`, review all generated diffs and rerun without the flag. Do not edit generated files by hand.

`scripts/build-app.sh` builds arm64 and x86_64 in release configuration even for development bundles. It signs Sparkle components inside out, signs the app with the hardened runtime and verifies the signature. Without an override it selects an Apple Development identity. Only the `--release` option commits a build-number change. `scripts/vo.sh` is a live-test tool, not a runtime dependency.

## 8. Decisions and their reasons

| Choice | Reason and constraint | Source |
|---|---|---|
| Carbon registrations instead of a global key-event tap | Register combinations for the current context. Deciding how to route a captured key sometimes requires an asynchronous check and explicit forwarding. | `FloSystem/HotKeys.swift`, `FloEngine/Engine.swift` |
| Separate AX and VoiceOver actors | Neither synchronous system call belongs on the UI actor. A timeout bounds one call, not a multi-step command. | `FloSystem/AX.swift`, `FloSystem/VoiceOver.swift` |
| Ordered input checks and a separate serial command queue | Preserve press order during cursor detection without delaying release handling. Serialize command effects across suspension points; keep ongoing monitors outside that queue. | `Engine.admit`, `enqueue`, `Watches` |
| Poll monitors with feature-specific element lifetimes | Not all changes arrive as AX notifications. `Watches.waitForNextPoll` waits 100 ms between reads. A slow read adds to that interval. | `FloEngine/Watches.swift` |
| Bound reuse rather than ban all caching | Meters reuse a strip while its name matches. MIDI refreshes its field after ten reads or a read failure. The plug-in monitor rereads the parameters and stops on failure. | `InspectorMeters.swift`, `MidiEvents.swift`, `PlugIns.swift` |
| One Swift registry instead of a parallel catalog | Runtime installation and the reference use the same declarations. Independent baselines expose changes in bindings and precedence. | `FloFeatures.sections`, `KeymapTests.swift` |

## 9. Behavior changes on purpose

These are intentional differences from the KM port or earlier native builds, not a second command catalog. `COMMANDS.md` lists current commands. `Tests/Baselines/Keymap.txt` pins bindings and action types; `Routing.txt` pins competing routes. Neither proves a live AX interaction.

### Inspector and routing

- Inspector is a scope, not a mode. There is no manual, temporary or automatic Inspector switch. Slash and backtick no longer toggle it. In Mix and Edit, the track-name check happens on each relevant press. A failed or absent match can expose another command on the same key. See section 3 and `FloEngine/Scope.swift`.
- Tap and hold replace single and double press. Releasing before the threshold selects the first action; two quick taps do not select the hold action. The stored timeout key survives as the hold time (section 6). See `Engine.startTapOrHold`.
- Ctrl+Cmd+Left/Right pan on a track and otherwise fall back to track-view shortcuts unless a menu or editor takes the key. Inspector pan and volume steps repeat while held. Opt+- remains the all-tracks view toggle but sends Ctrl+Opt+- to Pro Tools. See `Inspector.swift`, `InspectorControls.swift` and `Shortcuts/KeyAnnouncements.swift` under `FloFeatures`.
- In a plug-in window, Ctrl+Cmd+Up/Down repeatedly step the current view parameter while held. `FloFeatures/PlugIns/PlugIns.swift` calls `PlugInWindow.stepParameter`, which requires an AX slider, sends AXIncrement or AXDecrement and reads the value description. A named view entry alone is not enough.
- AudioSuite actions require the AudioSuite kind. A Mix, Edit or plug-in title containing “Audio Suite:” does not qualify. Window-specific queued input is discarded after a window switch, even between same-title instances. Any-window commands still require the same front process. See `ProToolsWindowKind.swift` and `Engine.invalidReason`.
- VoiceOver communication is checked through the Flo Tools startup announcement, not a silent speech request on Pro Tools launch. A failed reply is not proof that VoiceOver control is disabled. See `AppDelegate.askForPermissionsAndAnnounce` and `Lifecycle.announceStartup`.

### Native dialog shortcuts

`FloFeatures/Tracks/NewTracksAnnouncements.swift` scopes commands to New Tracks. Cmd+Left/Right change format, Cmd+Up/Down type and Opt+Cmd+Up/Down timebase. `KeyAnnouncements.announceChange` attempts a baseline read, sends the key even if that read failed, then reads back the result. With multiple rows, speech identifies changed rows or reads all rows if none changed. Add/remove shortcuts announce the row count after an extra 100 ms to leave room for native focus speech. See `NewTracksDialog.swift` and `NewTracksAnnouncementsTests.swift`.

`FloFeatures/Shortcuts/DashboardAnnouncements.swift` handles Cmd+R, Cmd+B, Cmd+F, Cmd+I and Cmd+G for sample rate, bit depth, file type, I/O settings and Interleaved respectively. The bindings cover `.other` and `.tabbedSetup` because the title alone cannot identify the Dashboard. `FloProTools/Dashboard.swift` looks for the selected New tab and setting identifiers. The hotkey passes through; Flo Tools does not move focus and speaks only an available result. A spoken value does not establish that the shortcut changed it.

### Freeze and DSP

- `InspectorControls.swift`: tap F reads the Edit freeze button. Hold presses it and replaces the previous freeze watch. The watch waits without a deadline for a different button name, retrying busy-app errors. Cmd+. forwards Pro Tools' cancel shortcut and stops the watch. Cancellation need not change the button name.
- `ProToolsApp.shownFrozenTracks()` in `FloProTools/ProToolsWindows.swift` uses shown Edit Track List rows and reads freeze states for audio, aux, instrument and routing-folder tracks. Missing freeze controls count as unreadable, not unfrozen. `FloFeatures/Tracks/TrackStatus.swift` reports frozen tracks on Opt+Shift+F and verifies unfreezing on hold. The Frozen Tracks chooser under Ctrl+Opt+Shift+L acts only on chosen tracks (`FloFeatures/Tracks/TrackLists.swift`, `FloProTools/TrackQuery.swift`).
- `MixWindow.swift` locates the DSP button by `dspm`. `DSPMode.swift` parses its label into native, explicitly enabled, automatically enabled or safe. Unknown labels throw. Inspector D speaks the mode on tap. Hold presses the button in any mode and speaks the result only if Mix or Edit is still in front, so it does not interrupt a routing warning (`Inspector.swift`).
- The track chooser separates DSP Tracks, Auto-Enabled DSP Tracks, DSP Safe Tracks and Native Tracks. Only the explicit DSP list allows Toggle DSP. It rechecks the mode before pressing and verifies a change, not necessarily a return to Native. `TrackQuery.swift` rejects changes through the three read-only queries. See `DSPModeTests.swift`.

### Delay compensation from the screen

Pro Tools 2026.11 exposes the Mix window's Delay Compensation view neither to AX nor, per track, to its scripting interface (checked 2026-12-27). Inspector Y therefore reads a picture. Remove this in favor of AX once Avid labels the view.

- `FloSystem/ScreenReader.swift` pictures one window with ScreenCaptureKit (macOS 14 or later), crops it in memory and recognizes text with Vision. Screen Recording is requested on first use, not at launch. Pictures are never logged, saved or sent.
- `FloProTools/DelayCompensation.swift` finds the rows by their "dly" and "cmp" labels and reads each value twice: with the whole view, and alone, repeated side by side, because Vision misses single digits. Readings that differ, or no reading, are an error, never a guess. The color of the delay row gives green, orange, red or dimmed. Dimmed means the track is inactive or its delay reporting is bypassed; the Mute button tells which. Red has not been seen live.
- A track counts as in view when its whole name is inside the Mix window and right of the Track List. Hit tests do not work for this: they did not find the names of visible tracks (seen 2026-12-27). Otherwise the Mix window is scrolled first, with the wheel, because VoiceOver announces every menu that opens. The context menu's Scroll Into View is used when the wheel cannot reach the window or does not move it.
- Y first checks Options > Delay Compensation. When it is unchecked, Y says so and stops. It does not check it, because that changes how the whole session plays.
- A master track shows only its delay, so Y reads that row alone and says there is no offset or compensation; hold is refused. VCA, MIDI and basic folder tracks have no delay compensation, so Y says that at once, going by the kind in the track name. On other tracks both labels must be found, so a cut off view is never read.
- Opt+Shift+Y speaks the red and orange delays of all shown tracks. Pro Tools draws only strips in view, so it scrolls through the Mix window and back. It reads only the color on each track, and the number on red and orange ones.
- Opt+Shift+Cmd+Y reads the color of the "cmp" row: green on, blue always on, red over the limit, gray or dimmed bypassed. Red has not been seen live. An inactive track is dimmed too, so its Mute button is checked first. Hold sends Command-Control-click and succeeds only when the color changes and reads the same twice. Pro Tools changes every track when Option is down too, and the selected ones with Shift, and both are in the hotkey. The command therefore asks for the keys to be let go, waits for that, and checks again just before the click.
- When the rows are not on screen and View > Mix Window Views > Delay Compensation is unchecked, Y checks it, says so and leaves it on. The screen is tried first, so an outdated check mark alone does not make Y hide the view.
- Tap works from Mix and Edit, as other Inspector commands do. The picture is of the Mix window alone, so windows over it do not matter. When one hides it completely, Mix is brought to front for the reading and then Edit again, because an app may stop drawing a window nobody can see.
- Hold clicks, so it needs Mix in front and no window of any app over the track's view. Windows at the Dock's layer or above, such as the VoiceOver cursor, do not count as covering. From Edit it says it is switching, waits until Y is let go, sends Pro Tools' Cmd+= and goes back to Edit after Return or Escape.
- Hold checks this again, and that the view is where it was read, before clicking the offset. Pro Tools opens the field but does not report it to Accessibility (checked live 2026-12-27), so the command compares pictures of the offset from before and after the click. Without a change it sends Escape and fails.
- While the field is open, a suspension keeps Flo Tools off all keys, because typed digits would run insert commands. It starts once Y is let go, so Y does not repeat into the field. A watch ends it on Return, Enter, Escape, a click, or when another window or app comes to front, and always says so. If the opening cannot be spoken, Escape closes the field.

### Selected-track movement

`FloFeatures/Tracks/TrackMovement.swift` binds Ctrl+Shift+Cmd+P to earlier and Ctrl+Shift+Cmd+semicolon to later in Mix and Edit. Both use a vertical Track List drag after modifiers are released. The operation has three parts:

1. Plan. `FloProTools/TrackMove.swift` builds the expected order from selected row indices. Nonadjacent selections gather into a block before the first selection's earlier neighbor or after the last selection's later neighbor. Relative order within each group is preserved. At the outer edge there is no drag. Hidden rows participate. Strip a displayed number or hidden blank number field only when View > Track Number is on.
2. Prepare. `TrackReorder.swift` requires unique names and reacquires the table for snapshots. Temporarily closing selected open folders reveals which rows belong to their blocks. `TrackMoveFold` validates the removed rows. Folder changes wait for the context menu to close and for the new state. To account for scrolling, the code hit-tests the viewport, temporarily selects rows to measure a boundary and restores selection. It makes at most eight attempts to locate the drag endpoints.
3. Drag and verify. Recheck the snapshot before dragging. The gesture checks the window, sends three drag motions with 150 ms pauses and defers mouse-up. Compare the resulting rows and selection with the plan. After reopening folders, check the expanded rows and selection again. Cleanup uses separate tasks so cancellation does not immediately cancel restoration.

Verification covers exposed order, names, shown/hidden flags, folder state and selection. It cannot independently establish parent membership. Native dragging at an open folder boundary can move tracks into or out of the folder. A failed verification is not an undo. See `TrackMovementTests.swift` for the model and use an approved live session for the gesture.

## 10. Not done on purpose

- No KM interpreter, command plug-in system or parallel command catalog. Plug-in views are data, not executable commands (`FloFeatures.sections`, `PlugInView.swift`).
- No buffering of ambiguous keys while a title is unknown (`Engine.waitsForWindow`). No persistent Inspector mode (`Scope.swift`).
- No blanket AX cache. Reuse is specific to the monitor and its invalidation rules (section 8).
- No telemetry or runtime shell scripts. Permission recovery invokes `tccutil` directly for this app (section 6). Build, signing and VoiceOver test scripts are development tools.

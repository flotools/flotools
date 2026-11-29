# Flo Tools

Flo Tools makes Pro Tools faster to use with the VoiceOver screen reader. It is a menu bar app for macOS that reads and controls Pro Tools through the macOS Accessibility API, so you can check and change tracks, inserts, sends, counters, transport settings, fades and plug-ins from the keyboard and hear the result.

Flo Tools used to be a library of Keyboard Maestro macros. It is now a native Mac app and no longer needs Keyboard Maestro. The native app is in beta: expect problems, and do not rely on it for sessions or deadlines that matter.

## Acknowledgements

Flo Tools was first developed as a concept by Chi Kim and Rocco Fiorentino in the [Assistive Music Technology Lab](http://berklee.edu/amtlab) at Berklee College of Music. After the initial project at Berklee was completed, Slau Halatyn joined the team, and the group continued developing it outside the classroom. Many thanks to Chi Kim for his countless hours of scripting, to Rocco Fiorentino for his scripting contributions and documentation, and to Slau Halatyn for his invaluable feedback and expert knowledge of Pro Tools.

## Disclaimer and license

Support is only available through a volunteer-based community.

Flo Tools  
Copyright (C) 2016 Chi Kim  
Copyright (C) 2016 Rocco Fiorentino  
Copyright (C) 2016 Slau Halatyn

Flo Tools is free software. You can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

Flo Tools is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY, expressed or implied, of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the [GNU General Public License](https://www.gnu.org/licenses/) for more details.

## Table of contents

- [System requirements](#system-requirements)
- [Download and installation](#download-and-installation)
- [Moving from the Keyboard Maestro version](#moving-from-the-keyboard-maestro-version)
- [Setting up Pro Tools](#setting-up-pro-tools)
- [Using Flo Tools](#using-flo-tools)
- [Updates](#updates)
- [Uninstalling](#uninstalling)
- [Reporting issues](#reporting-issues)
- [Building from source](#building-from-source)

## System requirements

- macOS 13 Ventura or later, on Apple silicon or Intel.
- Pro Tools. The app is developed and tested with Pro Tools 26.10. Older versions have not been tested.
- VoiceOver. Flo Tools pauses itself while VoiceOver is off, so it does not get in the way of sighted users of the same Mac.

## Download and installation

Download Flo Tools from the [Releases page](https://github.com/flotools/flotools/releases). Betas are marked as pre-releases.

1. Unzip the download and move Flo Tools to the Applications folder. Launch on Login turns itself on only for a copy opened from there.
2. Open Flo Tools. It has no Dock icon; it runs in the menu bar, and VoiceOver says "Flo Tools started."
3. Allow the two permissions macOS asks for: Accessibility, so Flo Tools can read and control Pro Tools, and control of VoiceOver, so it can speak and read the VoiceOver cursor.
4. In VoiceOver Utility, General, check "Allow VoiceOver to be controlled with AppleScript." If this is off or VoiceOver does not answer, the system voice says "Flo Tools could not communicate with VoiceOver" at launch.

If a permission was refused or stops working, use the Permissions submenu in the Flo Tools menu. While a permission is missing, it offers "Grant Accessibility Access…" or "Allow Control of VoiceOver…", which reset Flo Tools' entry and ask again. "Reset All Permissions…" resets every Flo Tools entry and relaunches the app.

On first launch, Flo Tools copies its plug-in view files into `~/Library/Application Support/Flo Tools/Plug-In Views/`. It never overwrites files that are already there.

## Moving from the Keyboard Maestro version

- Turn off the Flo Tools macros in Keyboard Maestro, or quit Keyboard Maestro Engine. Otherwise both take the same keys.
- Preferences start at their defaults. Settings from the Keyboard Maestro version are not carried over.
- Every Keyboard Maestro command except Flo Mouse was ported with the same keys and windows, apart from the changes below. Flo Mouse will become a separate project. The Virtual Extended Keyboard is not part of the app.
- Double press is replaced by hold. Where a command had a single and a double action, tap the key for the first and hold it for the second. A tap runs as soon as you let go.
- There is no Inspector mode to turn on. The Inspector keys work whenever the VoiceOver cursor is on a track name. Toggle Inspector (`/`) and the temporary Inspector (backtick) are gone, and those keys now go to Pro Tools.
- The Inspector pan and volume keys repeat while held.
- AudioSuite keys work only in AudioSuite windows.
- New commands include announcements in the New Tracks dialog and the New Session Dashboard, Speak Shown Frozen Tracks (Opt+Shift+F), moving selected tracks (Ctrl+Shift+Cmd+P and Ctrl+Shift+Cmd+semicolon), DSP mode on Inspector D, more lists in List Tracks with Flo Tools (Ctrl+Opt+Shift+L), and Ctrl+Cmd+Up and Down to change a plug-in parameter. See [COMMANDS.md](COMMANDS.md).
- Keys can no longer be changed. In the Keyboard Maestro version you could edit a macro's hotkey.

The previous documentation, including the Keyboard Maestro change log, is kept in [`reference/README (Keyboard Maestro).md`](reference/README%20(Keyboard%20Maestro).md).

## Setting up Pro Tools

Flo Tools reads what Pro Tools shows on screen. If a control is hidden, Flo Tools cannot find it. For all commands to work:

1. Keep both the Mix and Edit windows open.
2. Show the Track List in the Mix window.
3. In the Edit window's toolbar menu, check Transport, MIDI Controls and Expanded Transport.
4. Set Edit window track heights to Medium or taller. Pro Tools shows a track's freeze button only at Medium or taller.
5. Show the inserts and sends you want to check, for example inserts A to E in the View menu.
6. In Pro Tools Preferences, Display tab, check Function and Details under Basics, Tooltips.
7. Flo Tools' keys are defined by their position on a US (ANSI) keyboard. If you use another layout, add U.S. in System Settings, Keyboard, Input Sources, and switch to it in Pro Tools.

`reference/Flo Tools Key Set.ptpreset` is a Pro Tools keyboard shortcut set from the Keyboard Maestro version. It adds Cmd+Return for renaming tracks and Ctrl+Opt+Shift+S for Spot Clip to Insertion. The app does not install it; import it in Pro Tools' Keyboard Shortcuts window if you want those shortcuts.

## Using Flo Tools

### Commands

The full list of commands, with their keys, the windows they work in and what they do, is in [COMMANDS.md](COMMANDS.md). It is generated from the app's code, so it always matches the current version.

Every key works only while Pro Tools is in front, and only in the windows listed for it. A key that Flo Tools does not use in the current window goes to Pro Tools as usual.

To find a command without the list, choose the "active commands" item in the Flo Tools menu. It shows how many commands work in the current window out of the total. It opens a searchable table of the commands that work in the window you came from, with their keys. Select one and press Return or the Execute button to run it in that window.

### Tap and hold

Many commands have two actions: a tap speaks a state and a hold changes it. For example, in the Inspector, tapping S speaks the track's solo state and holding S switches it. A hold is a key held down for the hold time set in Preferences, 200 ms unless you change it. Letting go sooner counts as a tap.

### The Inspector

The Inspector keys act on one track: the track whose name the VoiceOver cursor is on, in the Mix or Edit window. Move the VoiceOver cursor to a track name and do not interact with the track. Then, for example, 1 to 0 speak inserts A to J, Ctrl+1 to Ctrl+0 speak sends A to J, S, M and R speak solo, mute and record arm, and Ctrl+Cmd+Up and Down change the volume.

When the VoiceOver cursor is not on a track name, the same key does what it does without the Inspector: another Flo Tools command for that key runs, or the key goes to Pro Tools. While a menu or a text field is open, keys go to Pro Tools, so you can type in a comments field or a counter. If Pro Tools' Commands Keyboard Focus is on, single letters away from a track name run Pro Tools' own single-key commands.

### Sounds

Flo Tools plays two sounds. "Done" means an action has finished, for example after a hold. "Progress" means a longer job is still working, for example unsoloing every track in a large session.

### Plug-in views

Plug-in views give a keyboard path through a plug-in's parameters, including some that VoiceOver cannot reach. Each view is a text file in `~/Library/Application Support/Flo Tools/Plug-In Views/`. In a plug-in window, Cmd+0 loads the default view, Cmd+1 to Cmd+9 load views 1 to 9, and Ctrl+arrows move between parameters. Flo Tools ships views for Dyn3, EQ3 7-Band and the Channel Strip. To make a view for another plug-in, open it and choose Display Plug-In View Template in the Flo Tools menu. The file format is described on the [Plugin Views page](https://flotools.org/Plug-In%20Views/), which was written for the Keyboard Maestro version.

### The Flo Tools menu

- Flo Tools Enabled: turns all of Flo Tools' keys off or on. Flo Tools also pauses on its own while VoiceOver is off or the Pro Tools Keyboard Shortcuts window is open, and the menu then says why.
- Display Plug-In View Template, while a plug-in window is in front.
- Permissions: see [Download and installation](#download-and-installation).
- Active commands: the searchable command table described above.
- Preferences… (also Ctrl+Cmd+, in Pro Tools): Launch on Login and the hold time. Launch on Login is turned on the first time you open Flo Tools from the Applications folder.
- Turn On Log and Turn Off Log: see [Reporting issues](#reporting-issues).
- Updates: the version number, Check for Updates…, and the update settings.
- Quit Flo Tools.

## Updates

Flo Tools updates itself with [Sparkle](https://sparkle-project.org). The Updates submenu has Check for Updates… and four settings: Automatically Check for Updates, Automatically Download Updates, Automatically Install Updates (install a downloaded update right away and restart Flo Tools) and Include Beta Updates. When an update is found in the background, VoiceOver tells you, because the update window can open behind Pro Tools.

## Uninstalling

1. In Flo Tools Preferences, uncheck Launch on Login, then quit Flo Tools.
2. Move Flo Tools from the Applications folder to the Trash.
3. To remove everything else, delete `~/Library/Application Support/Flo Tools/` (back up any plug-in views you made first) and `~/Library/Logs/Flo Tools/`. Preferences are stored under `com.chikim.FloTools`; remove them with `defaults delete com.chikim.FloTools` in Terminal.

If Flo Tools was deleted with Launch on Login still on, also delete `~/Library/LaunchAgents/com.chikim.FloTools.plist`.

## Reporting issues

Search the [issues on GitHub](https://github.com/flotools/flotools/issues) first. If nothing matches, create a new issue and describe what you pressed, where the VoiceOver cursor was, what you expected and what you heard.

Before reporting, check that the control Flo Tools reads is shown in Pro Tools. For example, if pressing 1 on a track says nothing useful, make sure inserts A to E are shown in the View menu.

A diagnostic log helps a lot:

1. Choose Turn On Log in the Flo Tools menu.
2. Do what goes wrong.
3. Choose Turn Off Log. Flo Tools adds a snapshot of the front Pro Tools window, closes the file and shows it in Finder.
4. Attach the file to your issue.

Logs are saved in `~/Library/Logs/Flo Tools/`, one file each time you turn the log on. They include track names, window titles, session names and what Flo Tools spoke, so check the file before you share it. Flo Tools never uploads anything.

## Building from source

Flo Tools is a Swift package and needs Xcode or the Swift toolchain that comes with it.

- Build: `swift build`
- Test: `swift test`
- App bundle: `scripts/build-app.sh` builds and signs `build/Flo Tools.app` with your first "Apple Development" identity, or the one in `FLO_SIGN_IDENTITY`. Use the same identity every time, because macOS ties the Accessibility and VoiceOver permissions to it.

The design and the reasons behind it are in [plan.md](plan.md). How the Keyboard Maestro macros map to the Swift code is in [PORTING.md](PORTING.md) and `reference/macros/INDEX.md`. Contributor rules, project layout and live testing steps are in [AGENTS.md](AGENTS.md).

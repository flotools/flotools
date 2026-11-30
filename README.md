# Flo Tools

This open source product is designed to enhance the accessibility of Pro Tools for visually-impaired users   by streamlining and automating tasks to dramatically improve workflows.

Flo Tools used to be a library of Keyboard Maestro macros. It is now a native Mac app and no longer needs Keyboard Maestro. The native app is in beta.

## Disclaimer and license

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

- macOS 13 Ventura or later.
- Pro Tools. The app is developed and tested with Pro Tools 26.10. Older versions have not been tested.
- VoiceOver. Flo Tools pauses itself while VoiceOver is off, so it does not get in the way of sighted users of the same Mac.

## Download and installation

Download Flo Tools from the [Releases page](https://github.com/flotools/flotools/releases). Betas are marked as pre-releases.

1. Unzip the download and move Flo Tools to the Applications folder.
2. In VoiceOver Utility, General, check "Allow VoiceOver to be controlled with AppleScript." If this is off or VoiceOver does not answer, the system voice says "Flo Tools could not communicate with VoiceOver" at launch.
3. Open Flo Tools to run in the menu extras.
4. Allow the two permissions macOS asks for: Accessibility, so Flo Tools can read and control Pro Tools, and control of VoiceOver, so it can speak and read the VoiceOver cursor.

If a permission was refused or stops working, use the Permissions submenu in the Flo Tools menu. While a permission is missing, it offers "Grant Accessibility Access…" or "Allow Control of VoiceOver…", which resets Flo Tools' entry and asks again. "Reset All Permissions…" resets every Flo Tools entry and relaunches the app.

On first launch, Flo Tools copies its plug-in view files into `~/Library/Application Support/Flo Tools/Plug-In Views/`.

## Moving from the Keyboard Maestro version

- Turn off the Flo Tools macros in Keyboard Maestro, or quit the Keyboard Maestro Engine. Otherwise both the older (legacy) version of Flo Tools and the new Flo Tools beta will conflict with each other.
- Every Keyboard Maestro command except Flo Mouse was ported with the same keys and windows, apart from the changes below.
- Flo Mouse is integrated into [Virtual Extended Keyboard Mouse](https://chigkim.github.io/Virtual-Extended-Keyboard/) with more features.
- Double press is replaced by hold. Where a command had a single and a double action, tap the key for the first and hold it for the second. A tap runs as soon as you let go.
- There is no Inspector mode to turn on. The Inspector keys work whenever the VoiceOver cursor is focused on a track within the Mixer or timeline as before. Toggle Inspector (`/`) and the temporary Inspector (backtick) are gone, and those keystrokes now go to Pro Tools.
- Holding down the Inspector pan and volume shortcuts now results in faster changes.

## Setting up Pro Tools

Flo Tools reads what Pro Tools shows on screen. If a control is hidden, Flo Tools cannot find it. For all commands to work:

1. Keep both the Mix and Edit windows open.
2. Show the Track List in the Mix window.
3. In the Edit window's toolbar menu, check Transport, MIDI Controls and Expanded Transport.
4. Set Edit window track heights to Medium or larger.
5. In Pro Tools Preferences, Display tab, check Function and Details under Basics, Tooltips.
6. Flo Tools' keys are defined by their position on a US (ANSI) keyboard. If you use another layout, add U.S. in System Settings, Keyboard, Input Sources, and switch to it in Pro Tools.

## Using Flo Tools

### Commands

Every key works only while Pro Tools is in front, and only in the windows listed for it. A key that Flo Tools does not use in the current window goes to Pro Tools as usual.

To find a command without the list, choose the "active commands" item in the Flo Tools menu. It shows how many commands work in the current window out of the total. It opens a searchable table of the commands that work in the window you came from, with their keys. Select one and press Return or the Execute button to run it in that window.

### Tap and hold

Many commands have two actions: a tap speaks a state and a hold changes it. For example, in the Inspector, tapping S speaks the track's solo state and holding S switches it. A hold is a key held down for the hold time set in Preferences, 200 ms unless you change it. Letting go sooner counts as a tap.

### The Inspector

The Inspector keys act on one track: the track whose name the VoiceOver cursor is on, in the Mix or Edit window. Move the VoiceOver cursor to a track name and do not interact with the track. Then, for example, 1 to 0 speak inserts A to J, Ctrl+1 to Ctrl+0 speak sends A to J, S, M and R speak solo, mute and record arm, and Ctrl+Cmd+Up and Down change the volume.

When the VoiceOver cursor is not on a track name, the same key does what it does without the Inspector: another Flo Tools command for that key runs, or the key goes to Pro Tools. While a menu or a text field is open, keys go to Pro Tools, so you can type in a comments field or a counter or use first letter navigation as normal.

### Sounds

Flo Tools plays two sounds. "Done" means an action has finished, for example after a hold. "Progress" means a longer job is still working, for example unsoloing every track in a large session.

### Plug-in views

Plug-in views give a keyboard path through a plug-in's parameters, including some that VoiceOver cannot reach. Each view is a text file in `~/Library/Application Support/Flo Tools/Plug-In Views/`. In a plug-in window, Cmd+0 loads the default view, Cmd+1 to Cmd+9 load views 1 to 9, and Ctrl+arrows move between parameters. Flo Tools ships views for Dyn3, EQ3 7-Band and the Channel Strip. To make a view for another plug-in, open it and choose Display Plug-In View Template in the Flo Tools menu. The file format is described on the [Plugin Views page](https://flotools.org/Plug-In%20Views/).

### The Flo Tools menu

- Flo Tools Enabled: turns all of Flo Tools' keys off or on. Flo Tools also pauses on its own while VoiceOver is off or the Pro Tools Keyboard Shortcuts window is open, and the menu then says why.
- Display Plug-In View Template, while a plug-in window is in front.
- Permissions: see [Download and installation](#download-and-installation).
- Active commands: the searchable command table described above.
- Preferences… (also Ctrl+Cmd+, in Pro Tools)
- Turn On Log and Turn Off Log: see [Reporting issues](#reporting-issues).
- Updates: the version number, Check for Updates…, and the update settings.
- Quit Flo Tools.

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

Logs are saved in `~/Library/Logs/Flo Tools/`, one file each time you turn the log on. They include track names, window titles, session names and what Flo Tools spoke, so check the file before you share it.

Support is only available through a volunteer-based community.

## Acknowledgements

Flo Tools was first developed as a concept by Chi Kim and Rocco Fiorentino in the [Assistive Music Technology Lab](http://berklee.edu/amtlab) at Berklee College of Music. After the initial project at Berklee was completed, Slau Halatyn joined the team, and the group continued developing it outside the classroom. Many thanks to Chi Kim for his countless hours of scripting, to Rocco Fiorentino for his scripting contributions and documentation, and to Slau Halatyn for his invaluable feedback and expert knowledge of Pro Tools.


Flo Tools  
Copyright (C) 2016 Chi Kim  
Copyright (C) 2016 Rocco Fiorentino  
Copyright (C) 2016 Slau Halatyn


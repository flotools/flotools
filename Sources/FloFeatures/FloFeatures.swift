import FloEngine
import FloProTools
import FloSystem

/// All commands. Each feature folder declares its own.
public enum FloFeatures {
    /// All commands. `session` is what they remember about the Pro Tools session; `openPreferences` shows the app's preferences panel.
    @MainActor
    public static func all(session: SessionState = SessionState(), openPreferences: @escaping @MainActor @Sendable () -> Void = {}) -> [Command] {
        sections(session: session, openPreferences: openPreferences).flatMap(\.commands)
    }

    /// The commands grouped by feature, in the order `COMMANDS.md` lists them.
    @MainActor
    static func sections(session: SessionState = SessionState(), openPreferences: @escaping @MainActor @Sendable () -> Void = {}) -> [(title: String, commands: [Command])] { [
        ("Inspector", Inspector.commands + InspectorControls.commands + InspectorMeters.commands(session.gainReduction)),
        ("Settings", SettingToggles.commands),
        ("Counters", Counters.commands),
        ("Tracks", TrackStatus.commands + TrackLists.commands + TrackMovement.commands),
        ("New Tracks dialog", NewTracksAnnouncements.commands),
        ("Fade dialogs", FadeDialogs.commands),
        ("Tabs", SelectedTab.commands),
        ("Plug-in windows", PlugIns.commands(session.plugInView)),
        ("AudioSuite", AudioSuite.commands),
        ("Key announcements", KeyAnnouncements.commands),
        ("Dashboard announcements", DashboardAnnouncements.commands),
        ("MIDI events", MidiEvents.commands(session.eventColumn)),
        ("MIDI Keyboard", MIDIKeyboard.commands(session.midiKeyboard)),
        ("Windows", WindowTools.commands),
        ("Clip drag", ClipDrag.commands(session.clipMark)),
        ("Preferences", PreferenceCommands.commands(openPreferences: openPreferences)),
    ] }

    /// Applies what the preferences control, like the KM Refresh Preference macro: the hold time. Called at launch, at Pro Tools launch and after the preferences panel saves.
    @MainActor
    public static func apply(_ preferences: Preferences, to engine: Engine) {
        engine.holdTime = .milliseconds(preferences.holdTime)
    }

    /// An engine with all commands installed, using the app's hotkeys and context monitor.
    @MainActor
    public static func makeEngine(session: SessionState, hotKeys: HotKeyCenter, contextMonitor: ContextMonitor, openPreferences: @escaping @MainActor @Sendable () -> Void) -> Engine {
        makeEngine(commands: all(session: session, openPreferences: openPreferences), hotKeys: hotKeys, contextMonitor: contextMonitor)
    }

    /// An engine with the given commands. Tests never start it, so the default hotkeys and monitor stay unused.
    @MainActor
    static func makeEngine(commands: [Command] = all(), hotKeys: HotKeyCenter = HotKeyCenter(), contextMonitor: ContextMonitor = ContextMonitor()) -> Engine {
        let engine = Engine(hotKeys: hotKeys, contextMonitor: contextMonitor)
        commands.forEach(engine.install)
        return engine
    }
}

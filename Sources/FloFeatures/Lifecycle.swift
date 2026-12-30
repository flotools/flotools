import FloEngine
import FloProTools
import FloSystem

/// What Flo Tools does on events rather than hotkeys: VoiceOver turning on and off, Pro Tools launching and quitting, and Pro Tools window changes.
///
/// In the KM version these were macros: Auto Toggle Flo Tools, Enable and Disable Flo Tools, Bypass Flo Tools in Keyboard Shortcuts window, Cancel Macros, Cleanup Variables, the launch duties of Check for Automatic Update (its update check is dropped), Refresh Preference, Deactivate Level and Gain Reduction Monitors, and the window trigger of Load Plugin Parameters for Default View. Here they are one policy, because they change Flo Tools itself rather than act in Pro Tools, and they must work while Flo Tools is suspended.
///
/// Owned by the main actor. The app creates one and calls `start()` before starting the engine.
@MainActor
public final class Lifecycle {
    /// Set while VoiceOver is off, so Flo Tools' keys go to Pro Tools. Replaces KM Auto Toggle Flo Tools.
    static let voiceOverOff = Suspension("VoiceOver is not running")
    /// Set while Pro Tools' Keyboard Shortcuts window is open, so the user can type any shortcut into it. As in KM, it holds while the window stays open behind another one.
    static let keyboardShortcuts = Suspension("the Pro Tools Keyboard Shortcuts window is open")
    /// A failed reply does not establish that VoiceOver control is disabled.
    static let startupSpeechFailed = "Flo Tools could not communicate with VoiceOver. Allow VoiceOver to be controlled with AppleScript in VoiceOver Utility."

    private let engine: Engine
    private let session: SessionState
    private let workspace: WorkspaceEvents
    private let preferences: @MainActor () -> Preferences
    private let inputConfigured: @MainActor () -> Bool
    private let markInputConfigured: @MainActor (Bool) -> Void
    private var midiSetupPolicy = MIDIInputSetupPolicy()
    private var midiSetupTask: Task<Void, Never>?
    /// The last Pro Tools window, by title and focus count, so a change of window can stop the meter watches and load a plug-in's view. The count is forgotten while another app is in front, because coming back counts as a new focus even in the same window.
    private var lastProToolsWindow: (title: String, number: Int?)?
    /// Numbers the checks for a still open Keyboard Shortcuts window, so only the latest result counts.
    private var shortcutsCheck = 0

    public init(engine: Engine, session: SessionState, workspace: WorkspaceEvents,
                inputConfigured: @escaping @MainActor () -> Bool = { true },
                markInputConfigured: @escaping @MainActor (Bool) -> Void = { _ in },
                preferences: @escaping @MainActor () -> Preferences) {
        self.engine = engine
        self.session = session
        self.workspace = workspace
        self.preferences = preferences
        self.inputConfigured = inputConfigured
        self.markInputConfigured = markInputConfigured
    }

    /// Applies the preferences and begins following VoiceOver, Pro Tools and the front window.
    public func start() {
        workspace.onChange = { [weak self] change in self?.handle(change) }
        engine.onContextChange = { [weak self] context in self?.contextChanged(context) }
        workspace.start()
        applyPreferences()
        voiceOverChanged(running: WorkspaceEvents.isVoiceOverRunning)
        Task { [session] in
            do { try await session.midiKeyboard.start() }
            catch { Log.warning(.app, "MIDI keyboard source: \(error)") }
        }
    }

    public func stop() {
        midiSetupTask?.cancel()
        workspace.stop()
        engine.onContextChange = nil
    }

    /// Applies what the preferences control, like KM Refresh Preference. At Flo Tools start and Pro Tools launch.
    private func applyPreferences() {
        FloFeatures.apply(preferences(), to: engine)
    }

    /// Uses the startup announcement itself to check communication, without a separate silent request.
    public func announceStartup() async {
        guard WorkspaceEvents.isVoiceOverRunning else {
            Log.info(.voiceover, "VoiceOver is off, skipping the startup announcement")
            return
        }
        do {
            try await VoiceOver.say("Flo Tools started.")
        } catch {
            Log.warning(.voiceover, "VoiceOver startup announcement failed: \(error)")
            SystemSpeech.say(Self.startupSpeechFailed)
        }
    }

    // MARK: Events

    private func handle(_ change: WorkspaceEvents.Change) {
        switch change {
        case .voiceOver(let running):
            voiceOverChanged(running: running)
        case .launched(bundleID: ProToolsApp.bundleID):
            Log.info(.app, "Pro Tools launched")
            applyPreferences()
        case .quit(bundleID: ProToolsApp.bundleID):
            // Like KM Cancel Macros and Cleanup Variables: nothing that was going on in Pro Tools can go on, and nothing remembered about its session applies to the next. KM also cleaned up on launch because its variables outlived the engine; here they start empty with Flo Tools.
            Log.info(.app, "Pro Tools quit")
            midiSetupTask?.cancel()
            midiSetupPolicy.resetAttempt()
            // Reset only once the cancelled runs and watches have ended, so none of them writes the old session's state back afterwards. Runs started meanwhile cannot reach Pro Tools, which has quit.
            let cancelled = engine.cancelAll()
            Task { [session] in
                await cancelled.value
                await session.reset()
                Log.info(.app, "session state reset")
            }
            engine.resume(Self.keyboardShortcuts)
            lastProToolsWindow = nil
        case .launched, .quit:
            break
        }
    }

    private func voiceOverChanged(running: Bool) {
        if running {
            engine.resume(Self.voiceOverOff)
        } else {
            engine.suspend(Self.voiceOverOff)
        }
    }

    private func contextChanged(_ context: FrontContext) {
        guard context.bundleID == ProToolsApp.bundleID else {
            lastProToolsWindow?.number = nil
            if engine.suspensions.contains(Self.keyboardShortcuts) { resumeIfShortcutsWindowClosed() }
            return
        }
        scheduleMIDIInputSetup(context)
        // Nil while the title of a newly front Pro Tools is still being read.
        guard let title = context.windowTitle else { return }
        if context.proToolsWindowKind == .keyboardShortcuts {
            engine.suspend(Self.keyboardShortcuts)
        } else if engine.suspensions.contains(Self.keyboardShortcuts) {
            resumeIfShortcutsWindowClosed()
        }
        let last = lastProToolsWindow
        let windowChanged = Self.isNewWindow(title, number: context.windowNumber, after: last)
        if last != nil, windowChanged {
            InspectorMeters.stopWatches(in: engine)
        }
        // Like KM Load Plugin Parameters for Default View on a focused window change, which includes moving between two instances of one plug-in, whose windows have the same title. A plug-in window showing another plug-in changes its title, which loads that plug-in's view too.
        if windowChanged, context.proToolsWindowKind == .plugIn {
            engine.fire(PlugIns.loadDefaultView, on: "plug-in window \"\(title)\" in front")
        }
        lastProToolsWindow = (title, context.windowNumber)
    }

    /// Explicit menu command for recovery after a manual disable or a failed setup.
    public func requestMIDIInputSetup() {
        guard midiSetupTask == nil else { return }
        markInputConfigured(false)
        midiSetupPolicy.resetAttempt()
        scheduleMIDIInputSetup(engine.context)
        if midiSetupTask == nil {
            Task { await VoiceOver.sayOrLog("MIDI input setup will run when a Pro Tools Edit or Mix window is in front and Flo Tools is enabled.") }
        }
    }

    private func scheduleMIDIInputSetup(_ context: FrontContext) {
        guard midiSetupTask == nil, midiSetupPolicy.shouldAttempt(
            configured: inputConfigured(),
            enabled: engine.isEnabled && engine.suspensions.isEmpty,
            context: context
        ) else { return }
        midiSetupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.midiSetupTask = nil }
            do {
                // Give Pro Tools time to finish focusing the document window.
                try await Task.sleep(for: .milliseconds(300))
                guard self.engine.context.processID == context.processID,
                      self.engine.context.proToolsWindowKind?.isTrackWindow == true,
                      self.engine.isEnabled, self.engine.suspensions.isEmpty,
                      !self.inputConfigured() else { return }
                self.midiSetupPolicy.begin(pid: context.processID)
                try await self.session.midiKeyboard.start()
                let result = try await ProToolsApp(pid: context.processID).enableFloToolsMIDIInput()
                self.markInputConfigured(true)
                Log.info(.app, "MIDI keyboard input setup: \(result)")
                if result == .enabled { await VoiceOver.sayOrLog("Flo Tools MIDI Keyboard input enabled.") }
            } catch is CancellationError {
                return
            } catch {
                Log.warning(.app, "MIDI keyboard input setup: \(error)")
                await VoiceOver.sayOrLog("Could not automatically set up Flo Tools MIDI Keyboard input. Retry from the Flo Tools menu, or enable it in Pro Tools MIDI Input Devices.")
            }
        }
    }

    /// Whether the window with `title` and focus count `number` is another one than `last`. Without a count, after another app was in front, only the title tells.
    nonisolated static func isNewWindow(_ title: String, number: Int, after last: (title: String, number: Int?)?) -> Bool {
        guard let last else { return true }
        if last.title != title { return true }
        guard let lastNumber = last.number else { return false }
        return lastNumber != number
    }

    /// Resumes once Pro Tools has no Keyboard Shortcuts window. A failed read keeps the suspension; the next window change checks again.
    private func resumeIfShortcutsWindowClosed() {
        shortcutsCheck += 1
        let number = shortcutsCheck
        Task { @MainActor in
            let open: Bool
            do {
                open = try await ProToolsApp.running().hasWindow(.keyboardShortcuts)
            } catch FloError.notFound {
                open = false
            } catch {
                Log.info(.engine, "could not check for the Keyboard Shortcuts window, staying suspended: \(error)")
                return
            }
            guard number == self.shortcutsCheck, !open else { return }
            self.engine.resume(Self.keyboardShortcuts)
        }
    }
}

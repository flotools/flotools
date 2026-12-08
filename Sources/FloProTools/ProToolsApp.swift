import AppKit
import FloSystem

/// Pro Tools as a running process: the one place that finds it and reaches its windows and keys. Process facts come from NSWorkspace and need no actor; window lookups message Pro Tools and run on `AccessibilityActor`.
public struct ProToolsApp: Sendable {
    public static let bundleID = "com.avid.ProTools"

    public let pid: pid_t

    public init(pid: pid_t) { self.pid = pid }

    /// The running Pro Tools, or `FloError.notFound("Pro Tools")`. Steps of one command run use the same instance, so keys and clicks go to one process.
    public static func running() throws -> ProToolsApp {
        ProToolsApp(pid: try runningApplication.required("Pro Tools").processIdentifier)
    }

    /// Whether this Pro Tools process is still running, for watches that outlive a command run.
    public var isRunning: Bool {
        NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
    }

    /// Pro Tools' version, or why it is not known. For the diagnostic log header.
    public static var version: String {
        guard let app = runningApplication else { return "not running" }
        let version = app.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String }
        return version ?? "running, version unknown"
    }

    private static var runningApplication: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    /// Sends a keystroke to Pro Tools without going through global hotkeys, and returns once it is posted.
    public func keystroke(_ combo: KeyCombo) async throws {
        try await Keyboard.press(combo, pid: pid)
    }

    /// Pro Tools' Suspend All Groups shortcut.
    static let suspendAllGroupsKey = KeyCombo(literal: "Cmd+Shift+G")

    /// Suspends or resumes all mix groups with Pro Tools' Suspend All Groups command (Cmd+Shift+G), which switches between the two, and waits up to 1 s for the Group List to show it. Call it only when the groups are known to be active (to suspend) or suspended by this run (to resume).
    /// Throws `FloError.couldNot` when the Group List does not change. A cancelled wait returns early: the command has been sent, and a cancelled job still resumes the groups.
    public func setGroups(suspended: Bool, in mix: MixWindow) async throws {
        let goal = suspended ? "suspend the mix groups" : "resume the mix groups"
        let start = ContinuousClock.now
        try await keystroke(Self.suspendAllGroupsKey)
        // Suspended groups lose the "Active " prefix in the Group List (checked live 2026-11-02).
        while try await mix.hasActiveGroups() == suspended {
            guard ContinuousClock.now - start < .seconds(1) else { throw FloError.couldNot(goal) }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        Log.info(.accessibility, "\(goal): Group List changed (\(Log.elapsed(since: start)))")
    }

    @AccessibilityActor
    public func mixWindow() throws -> MixWindow {
        MixWindow(try trackWindow(.mix))
    }

    @AccessibilityActor
    public func fadeDialog(_ kind: FadeDialog.Kind) throws -> FadeDialog {
        FadeDialog(try window(.fade(kind), "the \(kind.rawValue) dialog"))
    }

    @AccessibilityActor
    public func newTracksDialog() throws -> NewTracksDialog {
        NewTracksDialog(try window(.newTracks, "the New Tracks dialog"))
    }

    /// Presses tab `number` (from 1) of the focused window, such as Preferences or I/O Setup, whose tabs are its radio buttons, and returns the tab's name. The JXA used `windows[0]`, the front window.
    @AccessibilityActor
    public func selectTab(_ number: Int) throws -> String {
        let window = try frontWindow()
        let tab = try window.required("tab \(number)") { window in
            let tabs = try window.children(role: "AXRadioButton")
            return tabs.indices.contains(number - 1) ? tabs[number - 1] : nil
        }
        try tab.press()
        return try tab.name ?? ""
    }

    /// Whether any track is armed, hidden ones included. The Edit window's record status LED is named "Track Record Enabled" while a track is armed and "Record Enable status LED" otherwise (checked live 2026-11-02).
    @AccessibilityActor
    public func hasArmedTracks() throws -> Bool {
        let buttons = try editGroup(.transportView, subgroups: ["Normal Transport Buttons"])
        return try buttons.button("Track Record Enabled") != nil
    }

    /// The two windows that show one group per track, named by their title prefix.
    public enum TrackWindow: String, Sendable {
        case mix = "Mix"
        case edit = "Edit"

        var kind: ProToolsWindowKind {
            switch self {
            case .mix: .mix
            case .edit: .edit
            }
        }
    }

    /// The track whose name is under the VoiceOver cursor, as shown in `window`, like `mix.groups.byName(vo.voCursor.textUnderCursor())` in the JXA. Both windows name a track's group the same way, so the cursor can be in either. Used by runs not started by a key press; for a press, the engine checks the cursor before it accepts the press (`InspectorTarget`).
    public func trackUnderVoiceOverCursor(in window: TrackWindow = .mix) async throws -> TrackStrip {
        let element = try await trackWindow(window)
        let name = try await VoiceOver.cursorText().required("the VoiceOver cursor")
        return try await TrackStrip(named: name, in: element, window: window)
    }

    /// The track named `name` in `window`, for watches that follow the VoiceOver cursor and read its text themselves.
    @AccessibilityActor
    public func track(named name: String, in window: TrackWindow = .mix) throws -> TrackStrip {
        try TrackStrip(named: name, in: trackWindow(window), window: window)
    }

    @AccessibilityActor
    func trackWindow(_ window: TrackWindow) throws -> AXElement {
        try self.window(window.kind, "the \(window.rawValue) window")
    }

    /// Whether Pro Tools has a window of `kind`, focused or not, by the same title rule as `window(_:_:)`.
    @AccessibilityActor
    public func hasWindow(_ kind: ProToolsWindowKind) throws -> Bool {
        try firstWindow(kind, in: AXElement.application(pid: pid)) != nil
    }

    /// Whether the focused window can run a session command. Floating windows
    /// need an open session too, indicated by a Mix or Edit window in the app.
    @AccessibilityActor
    public func permitsSessionCommands(expectedTitle: String? = nil) throws -> Bool {
        let app = AXElement.application(pid: pid)
        guard let front = try app.focusedWindow,
              let title = try front.name,
              expectedTitle == nil || title == expectedTitle else { return false }
        let kind = ProToolsWindowKind(title: title)
        guard ProToolsWindowKind.sessionWindows.contains(kind),
              try front.role == "AXWindow",
              try front.bool("AXModal") != true,
              try front.elements("AXSheets").isEmpty else { return false }
        let subrole = try front.string("AXSubrole")
        guard subrole != "AXDialog", subrole != "AXSystemDialog" else { return false }
        if kind.isTrackWindow { return true }
        return try app.windows.contains { window in
            try window.name.map { ProToolsWindowKind(title: $0).isTrackWindow } == true
        }
    }

    /// Waits until Pro Tools is the front app and has a focused window, such as after one of Flo Tools' own windows gave the focus back. Throws `FloError.notFound` when that takes longer than `limit`.
    public func waitUntilFront(within limit: Duration = .seconds(3)) async throws {
        let deadline = ContinuousClock.now + limit
        while true {
            // While the front app changes, a missing focused window only means "not yet".
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, (try? await frontWindow()) != nil { return }
            guard ContinuousClock.now < deadline else { throw FloError.notFound("Pro Tools in front") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The focused window, or `FloError.notFound` naming `what`.
    @AccessibilityActor
    func frontWindow(_ what: String = "the front window") throws -> AXElement {
        try AXElement.application(pid: pid).required(what) { try $0.focusedWindow }
    }

    /// The first window of `kind`, by the title rule that also decides which commands apply, so a window a command was allowed in is the one it finds. `what` names it for the user, for example "the Mix window".
    @AccessibilityActor
    func window(_ kind: ProToolsWindowKind, _ what: String) throws -> AXElement {
        try AXElement.application(pid: pid).required(what) { try firstWindow(kind, in: $0) }
    }

    /// The one title rule behind `window(_:_:)` and `hasWindow`.
    @AccessibilityActor
    private func firstWindow(_ kind: ProToolsWindowKind, in app: AXElement) throws -> AXElement? {
        try app.windows.first { try $0.name.map(ProToolsWindowKind.init(title:)) == kind }
    }
}

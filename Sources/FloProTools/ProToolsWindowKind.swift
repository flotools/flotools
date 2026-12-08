import Foundation

/// What kind of Pro Tools window is in front, decided from its title. Every title is exactly one kind, so two key bindings for different kinds can never both apply, and the order of the checks below is the only rule for titles that fit two descriptions.
public enum ProToolsWindowKind: Sendable, Hashable, CustomStringConvertible {
    case mix
    case edit
    case plugIn
    case audioSuite
    case fade(FadeDialog.Kind)
    /// A window with setup tabs that Cmd+1 to 9 pick: I/O Setup, Peripherals, Preferences, Dashboard.
    case tabbedSetup
    case newTracks
    /// The Keyboard Shortcuts window, in which Flo Tools stands aside so any shortcut can be typed.
    case keyboardShortcuts
    case other

    static let keyboardShortcutsTitle = "Keyboard Shortcuts"

    /// Words that mark a tabbed setup window anywhere in its title, as in the KM Selected Tab group.
    static let tabbedSetupWords = ["I/O Setup", "Peripherals", "Preferences", "Dashboard"]

    /// Classifies a title. Comparisons ignore case, as Keyboard Maestro's did. Mix and Edit come first, so a session named "Dashboard" stays a Mix window; a plug-in window comes before AudioSuite, so "Plug-in: Audio Suite: X" is a plug-in window.
    public init(title: String) {
        func starts(with prefix: String) -> Bool { title.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil }
        func contains(_ text: String) -> Bool { title.range(of: text, options: .caseInsensitive) != nil }

        if starts(with: ProToolsApp.TrackWindow.mix.rawValue + ":") {
            self = .mix
        } else if starts(with: ProToolsApp.TrackWindow.edit.rawValue + ":") {
            self = .edit
        } else if starts(with: PlugInWindow.Kind.plugIn.titlePrefix) {
            self = .plugIn
        } else if contains(PlugInWindow.Kind.audioSuite.titlePrefix) {
            self = .audioSuite
        } else if let fade = FadeDialog.Kind.allCases.first(where: { title.caseInsensitiveCompare($0.rawValue) == .orderedSame }) {
            self = .fade(fade)
        } else if title.caseInsensitiveCompare("New Tracks") == .orderedSame {
            self = .newTracks
        } else if title.caseInsensitiveCompare(Self.keyboardShortcutsTitle) == .orderedSame {
            self = .keyboardShortcuts
        } else if Self.tabbedSetupWords.contains(where: contains) {
            self = .tabbedSetup
        } else {
            self = .other
        }
    }

    /// Session commands can also run from floating windows. Pro Tools gives
    /// several built-in dialogs ordinary window titles, so exclude those here.
    public static let sessionWindows: Set<Self> = [.mix, .edit, .plugIn, .audioSuite, .other]

    /// Whether this is the Mix or Edit window, which Close All Floating Windows keeps open.
    public var isTrackWindow: Bool { self == .mix || self == .edit }

    /// For the log and the keymap baseline.
    public var description: String {
        switch self {
        case .mix: "Mix"
        case .edit: "Edit"
        case .plugIn: "Plug-in"
        case .audioSuite: "AudioSuite"
        case .fade(let kind): kind.rawValue
        case .newTracks: "New Tracks"
        case .tabbedSetup: "setup tabs"
        case .keyboardShortcuts: "Keyboard Shortcuts"
        case .other: "other"
        }
    }
}

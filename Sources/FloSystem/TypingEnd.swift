import AppKit
import Carbon.HIToolbox

/// What ended typing in a field that the app does not expose to Accessibility.
public enum TypingEnd: Sendable, Equatable {
    /// Return or Enter.
    case entered
    /// Escape.
    case cancelled
    /// A click, which takes the keyboard from the field.
    case clicked

    /// Nil for a key that leaves the field open. With modifiers these keys are commands, for example of VoiceOver.
    init?(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return nil }
        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter: self = .entered
        case kVK_Escape: self = .cancelled
        default: return nil
        }
    }
}

/// Notes the first thing the user does that ends typing. It only listens: every key still reaches the app, and none is kept or logged. Needs the Accessibility permission, like the hotkeys' commands.
///
/// Owned by the main actor. The caller must call `stop()`.
@MainActor
public final class TypingEndMonitor {
    public private(set) var end: TypingEnd?
    private var monitor: Any?

    public init() {}

    public func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            // The click that opened the field can arrive here after the start.
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Keyboard.syntheticMarker else { return }
            let end = event.type == .leftMouseDown ? .clicked : TypingEnd(keyCode: Int(event.keyCode), modifiers: event.modifierFlags)
            MainActor.assumeIsolated {
                guard let self, self.end == nil else { return }
                self.end = end
            }
        }
        if monitor == nil { Log.error(.hotkeys, "could not listen for the end of typing") }
    }

    public func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

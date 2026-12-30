import AppKit
import FloSystem

/// The only Pro Tools MIDI input Flo Tools may change. The title and checkbox
/// role/value were verified in Pro Tools 2026.11.2 on macOS 27.3.1.
public enum MIDIKeyboardInput {
    public static let sourceName = "Flo Tools MIDI Keyboard"
    static let dialogTitle = "MIDI Input Devices"

    enum Decision: Equatable {
        case alreadyEnabled, enable, unavailable
    }

    /// Missing, ambiguous or unknown checkbox values must never be treated as off.
    static func decide(_ matchingValues: [String?]) -> Decision {
        guard matchingValues.count == 1 else { return .unavailable }
        switch matchingValues[0] {
        case "1": return .alreadyEnabled
        case "0": return .enable
        default: return .unavailable
        }
    }

    public enum Result: Sendable, Equatable {
        case alreadyEnabled, enabled
    }
}

extension ProToolsApp {
    /// Set up the virtual input through Pro Tools' own dialog. No preference file
    /// edits, global keyboard monitoring, simulated keystrokes or other devices.
    /// Must be called only after the CoreMIDI source is ready.
    @AccessibilityActor
    public func enableFloToolsMIDIInput() async throws -> MIDIKeyboardInput.Result {
        let app = AXElement.application(pid: pid)
        let before = try frontWindowFacts()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              try AXElement.keyboardFocusProcess() == pid,
              before.map({ ProToolsWindowKind(title: $0.title).isTrackWindow }) == true,
              before?.hasCloseButton == true,
              try !hasTextEntryFocus()
        else { throw FloError.couldNot("set up MIDI input while Pro Tools is not ready") }

        let bar = try app.required("the menu bar") { try $0.element("AXMenuBar") }
        let setup = try bar.required("the Setup menu") { try $0.child(role: "AXMenuBarItem", name: "Setup")?.children.first }
        let midi = try setup.required("the MIDI submenu") { try $0.child(role: "AXMenuItem", name: "MIDI")?.children.first }
        let item = try midi.required("the MIDI Input Devices menu item") {
            try $0.children(role: "AXMenuItem").first { item in
                let name = try item.name
                return name == "MIDI Input Devices..." || name == "MIDI Input Devices…"
            }
        }
        guard try item.isEnabled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { throw FloError.couldNot("open MIDI Input Devices") }
        try Task.checkCancellation()
        // A modal AX press may return cannotComplete after actually opening it.
        // Never press twice; look for the exact newly focused dialog instead.
        do { try item.press() }
        catch let error as FloError where error.isBusyApp { }

        let deadline = ContinuousClock.now + .seconds(3)
        var opened: AXElement?
        while ContinuousClock.now < deadline {
            if let focused = try? app.focusedWindow,
               (try? focused.name) == MIDIKeyboardInput.dialogTitle {
                opened = focused
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let dialog = opened else { throw FloError.notFound("the MIDI Input Devices dialog") }

        // Cancel only the exact dialog we opened if anything unexpected happens.
        // Do not touch another window or dismiss a dialog the user opened.
        var finished = false
        defer {
            if !finished, let focused = try? app.focusedWindow, focused.isSame(as: dialog),
               let cancel = try? dialog.button("Cancel") { try? cancel.press() }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CancellationError() }
        try Task.checkCancellation()
        let matches = try dialog.children(role: "AXCheckBox").filter { try $0.name == MIDIKeyboardInput.sourceName }
        let decision = MIDIKeyboardInput.decide(try matches.map { try $0.value })
        switch decision {
        case .unavailable:
            throw FloError.notFound("one unambiguous Flo Tools MIDI Keyboard input")
        case .alreadyEnabled:
            let cancel = try dialog.required("Cancel") { try $0.button("Cancel") }
            try cancel.press()
        case .enable:
            let checkbox = matches[0]
            guard try checkbox.isEnabled, let focused = try app.focusedWindow, focused.isSame(as: dialog),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            else { throw FloError.couldNot("enable the Flo Tools MIDI input") }
            try Task.checkCancellation()
            try checkbox.press()
            guard try checkbox.value == "1" else { throw FloError.couldNot("verify the enabled MIDI input checkbox") }
            let ok = try dialog.required("OK") { try $0.button("OK") }
            guard try ok.isEnabled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let focused = try app.focusedWindow, focused.isSame(as: dialog)
            else { throw FloError.couldNot("save the MIDI input setting") }
            try Task.checkCancellation()
            try ok.press()
        }
        finished = true
        let closeDeadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < closeDeadline {
            if let focused = try? app.focusedWindow, !focused.isSame(as: dialog) {
                return decision == .enable ? .enabled : .alreadyEnabled
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw FloError.couldNot("verify that MIDI Input Devices closed")
    }
}

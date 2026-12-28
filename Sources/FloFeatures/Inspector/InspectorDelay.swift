import Foundation
import FloEngine
import FloProTools
import FloSystem

/// The Inspector command for a track's Delay Compensation view, which Flo Tools reads from the screen.
enum InspectorDelay {
    static let speakEditDelay: CommandID = "inspector.speakEditDelay"
    /// Set while the offset field is open. Pro Tools does not report the field, so the check that passes typed keys on cannot see it, and digits would run insert commands.
    static let editing = Suspension("the delay offset field is open for typing")

    @MainActor
    static var commands: [Command] { [
        Inspector.command(speakEditDelay, "Speak/Edit Delay Compensation", summary: "Tap speaks the color of the track's delay, then its delay, offset and compensation. Hold opens the offset field for typing and says so. Return or Escape ends it and speaks the offset. From the Edit window, hold switches to the Mix window and back.", key: "Y", doneSound: .afterHold, tap: { run in
            let track = try await run.inspectorTrack()
            if let missing = missingText(track: track.name) {
                try await VoiceOver.say(missing)
                return
            }
            let app = ProToolsApp(pid: run.context.processID)
            try await app.requireDelayCompensationOn()
            let reading = try await fromMixWindow(app, otherwise: nothingShown(track)) { try await app.delayCompensation(of: track) }
            let isInactive = try await track.isInactive()
            try await VoiceOver.say(viewText(turnedOn: reading.turnedOn) + text(reading.value, isInactive: isInactive))
        }, hold: { run in
            let track = try await run.inspectorTrack()
            if let missing = missingOffsetText(track: track.name) {
                try await VoiceOver.say(missing)
                return
            }
            let app = ProToolsApp(pid: run.context.processID)
            try await app.requireDelayCompensationOn()
            guard try await app.frontTrackWindow() == .edit else {
                try await openOffset(run, track: track, app: app, returnsToEdit: false)
                return
            }
            // The click needs Mix in front. Y is let go first, because for a moment during the switch it is no hotkey and would repeat into Pro Tools.
            try await VoiceOver.say("Switching to the Mix window")
            await waitForRelease(of: run)
            try Task.checkCancellation()
            try await app.bringToFront(.mix)
            do {
                try await openOffset(run, track: track, app: app, returnsToEdit: true)
            } catch {
                await returnToEdit(app)
                throw error
            }
        }),
        Inspector.command("inspector.speakSwitchCompensation", "Speak/Switch Compensation", summary: "Tap speaks the color of the track's compensation, whether it is applied, and how much. Hold switches it and speaks the new state: on an audio track between always on and automatic, which is suspended while recording, and on an aux track between on and bypassed. Let go of the keys when told to. From the Edit window, hold switches to the Mix window and back.", key: "Opt+Shift+Cmd+Y", doneSound: .afterHold, tap: { run in
            let track = try await run.inspectorTrack()
            if let missing = missingOffsetText(track: track.name) {
                try await VoiceOver.say(missing)
                return
            }
            // Its numbers are dimmed as if it were bypassed.
            if try await track.isInactive() {
                try await VoiceOver.say("Inactive track")
                return
            }
            let app = ProToolsApp(pid: run.context.processID)
            try await app.requireDelayCompensationOn()
            let reading = try await fromMixWindow(app, otherwise: nothingShown(track)) { try await app.compensation(of: track) }
            try await VoiceOver.say(viewText(turnedOn: reading.turnedOn) + text(reading.value, track: track.name))
        }, hold: { run in
            let track = try await run.inspectorTrack()
            if let missing = missingOffsetText(track: track.name) {
                try await VoiceOver.say(missing)
                return
            }
            // Its numbers are dimmed as if it were bypassed.
            if try await track.isInactive() {
                try await VoiceOver.say("Inactive track")
                return
            }
            let app = ProToolsApp(pid: run.context.processID)
            try await app.requireDelayCompensationOn()
            let fromEdit = try await app.frontTrackWindow() == .edit
            // The hotkey's own Option and Shift would make the click change other tracks too, so nothing happens until the keys are up.
            try await VoiceOver.say("Release the keys to switch compensation")
            await waitForRelease(of: run)
            try await Keyboard.waitForModifiersReleased()
            func change() async throws -> (value: CompensationReading, turnedOn: Bool) {
                try await app.showingDelayView(otherwise: nothingShown(track)) { try await app.switchCompensation(of: track) }
            }
            let reading = try await fromEdit ? inMixWindow(app, change) : change()
            try await VoiceOver.say(viewText(turnedOn: reading.turnedOn) + text(reading.value, track: track.name))
        }),
    ] }

    private static func nothingShown(_ track: TrackStrip) -> FloError { .notFound("the delay compensation of \(track.name)") }

    /// Reads the Delay Compensation view with `body`, turning it on if needed. From the Edit window, Mix is shown only when it is hidden completely, because its picture could then be out of date.
    static func fromMixWindow<Value: Sendable>(_ app: ProToolsApp, otherwise nothingShown: FloError, _ body: () async throws -> Value) async throws -> (value: Value, turnedOn: Bool) {
        func read() async throws -> (value: Value, turnedOn: Bool) { try await app.showingDelayView(otherwise: nothingShown, body) }
        return try await app.isMixHidden() ? inMixWindow(app, read) : read()
    }

    /// Runs `body` with the Mix window in front, then goes back to the Edit window, also when `body` fails.
    private static func inMixWindow<Value: Sendable>(_ app: ProToolsApp, _ body: () async throws -> Value) async throws -> Value {
        try await app.bringToFront(.mix)
        do {
            let value = try await body()
            await returnToEdit(app)
            return value
        } catch {
            await returnToEdit(app)
            throw error
        }
    }

    /// A failure is only logged: the result of what was done in Mix matters more to the user, and VoiceOver says which window is in front.
    private static func returnToEdit(_ app: ProToolsApp) async {
        do { try await app.bringToFront(.edit) } catch { Log.error(.engine, "could not go back to the Edit window: \(error)") }
    }

    /// Opens the offset for typing with the Mix window in front, says so, and starts following the typing.
    private static func openOffset(_ run: CommandRun, track: TrackStrip, app: ProToolsApp, returnsToEdit: Bool) async throws {
        // Fails before the click when the view is off, so trying again never clicks twice.
        let (click, turnedOn) = try await app.showingDelayView(otherwise: nothingShown(track)) { try await app.clickDelayOffset(of: track) }
        guard try await app.offsetLooksChanged(since: click, of: track) else {
            try await app.keystroke(ProToolsApp.escapeKey)
            throw FloError.couldNot("open the offset field for typing")
        }
        await run.engine.watches.replace(speakEditDelay) { await followEditing(run, track: track, app: app, returnsToEdit: returnsToEdit) }
        // VoiceOver cannot see the field, so without this the user would not know that typed digits change the track. If it cannot be said, the field does not stay open.
        do {
            try await VoiceOver.say(viewText(turnedOn: turnedOn) + editingText(track: track.name, offset: click.offset))
        } catch {
            try await app.keystroke(ProToolsApp.escapeKey)
            await run.engine.watches.stop(speakEditDelay)
            throw error
        }
    }

    /// Waits until the key that started `run` is let go.
    private static func waitForRelease(of run: CommandRun) async {
        guard case .hotKey(let combo) = run.origin else { return }
        while KeyRepeat.system.isHeld(combo), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Keeps Flo Tools off the keys until the user ends typing, then speaks the offset. Every way it ends is spoken, because from then on keys are commands again.
    @MainActor
    private static func followEditing(_ run: CommandRun, track: TrackStrip, app: ProToolsApp, returnsToEdit: Bool) async {
        let monitor = TypingEndMonitor()
        monitor.start()
        defer {
            monitor.stop()
            run.engine.resume(editing)
        }
        // While the hotkey is registered, macOS keeps the held key's repeats from Pro Tools, which would otherwise type them into the field.
        await waitForRelease(of: run)
        guard !Task.isCancelled else { return }
        run.engine.suspend(editing)
        // After a switch from Edit, the engine hears about the Mix window a moment later.
        var mix: FrontContext?
        let deadline = ContinuousClock.now + .seconds(2)
        while monitor.end == nil {
            let now = run.engine.context
            if let mix {
                if !isSameWindow(now, mix) { break }
            } else if now.proToolsWindowKind == .mix {
                mix = now
            } else if ContinuousClock.now > deadline {
                break
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
        run.engine.resume(editing)
        guard let end = monitor.end else {
            await VoiceOver.sayOrLog(endText(nil, offset: nil))
            return
        }
        // Pro Tools draws the new value a moment after the key.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        // Read before going back, while Mix is sure to be drawn. After a click the user is working in Mix, so it stays in front.
        var offset: String?
        do { offset = try await app.delayOffset(of: track) } catch { Log.error(.engine, "could not read the offset after editing: \(error)") }
        if returnsToEdit, end != .clicked { await returnToEdit(app) }
        await VoiceOver.sayOrLog(endText(end, offset: offset))
    }

    private static func isSameWindow(_ a: FrontContext, _ b: FrontContext) -> Bool {
        a.processID == b.processID && a.windowNumber == b.windowNumber
    }

    /// Said before the result, because the view changes the Mix window and stays on.
    static func viewText(turnedOn: Bool) -> String { turnedOn ? "Delay Compensation view turned on. " : "" }

    static func editingText(track: String, offset: String?) -> String {
        "Editing delay offset, \(track.trimmingCharacters(in: .whitespaces)), \(offset.map { "now \($0)" } ?? "current value not readable"). Return or Escape to finish"
    }

    /// `end` is nil when another window or app came to front.
    static func endText(_ end: TypingEnd?, offset: String?) -> String {
        let result = switch end {
        case .entered: "Entered"
        case .cancelled: "Cancelled"
        case .clicked, nil: "Stopped editing delay offset"
        }
        guard end != nil else { return result }
        return "\(result), \(offset.map { "offset \($0)" } ?? "the offset could not be read")"
    }

    private static let masterText = "Master tracks have no offset or compensation"

    /// What Y says on a kind of track without delay compensation, whatever the windows and settings are. Nil for other kinds.
    static func missingText(track name: String) -> String? {
        DelayReading.kindWithoutDelay(track: name).map { "\($0.replacingOccurrences(of: "Folder", with: "folder")) tracks have no delay compensation" }
    }

    /// What hold says when there is no offset to edit.
    static func missingOffsetText(track name: String) -> String? {
        TrackKind(trackName: name) == .master ? masterText : missingText(track: name)
    }

    /// The color comes first here too. Green means less on an audio track, where Pro Tools suspends compensation while recording.
    static func text(_ reading: CompensationReading, track name: String) -> String {
        switch reading.state {
        case .on: "Green, compensation \(TrackKind(trackName: name) == .audio ? "automatic" : "on"), \(reading.compensation)"
        case .alwaysOn: "Blue, compensation always on, \(reading.compensation)"
        case .overLimit: "Red, over the limit, not compensated"
        case .bypassed: "Gray, compensation bypassed"
        }
    }

    /// The color comes first, because it says at once whether the track needs attention.
    static func text(_ reading: DelayReading, isInactive: Bool = false) -> String {
        let state = switch reading.state {
        case .green: "Green"
        case .orange: "Orange"
        case .red: "Red"
        case .dimmed: isInactive ? "Inactive track" : "Gray, delay reporting bypassed"
        }
        let delay = "\(state), delay \(reading.delay)"
        guard let adjustment = reading.adjustment else { return "\(delay). \(masterText)" }
        return "\(delay), offset \(adjustment.offset), compensation \(adjustment.compensation)"
    }
}

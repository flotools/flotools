import Foundation
import FloEngine
import FloProTools
import FloSystem

/// Flo Tools commands that speak which tracks have a state, and when the key is held, reset it on all of them: solo, mute, record arm, input monitoring, the safe states, selection, shown and hidden tracks, and tracks that reached 0 dB.
enum TrackStatus {
    @MainActor
    static var commands: [Command] { [
        flagCommand("floTools.speakSoloedTracksUnsoloAllTracks", "Speak Soloed Tracks, Unsolo All Tracks", key: "Opt+Shift+S", "Tap speaks the soloed tracks; hold unsolos them all. Hidden, inactive, master and solo safe tracks are left out.", .soloed, Wording(none: NoTracks.soloed, heading: "Soloed:"),
                  reset: Reset(suspendsGroups: true, verb: "unsolo", partly: "Unsoloed", done: "unsoloed all tracks.")),
        flagCommand("floTools.speakMutedTracksUnmuteAllTracks", "Speak Muted Tracks, Unmute All Tracks", key: "Opt+Shift+M", "Tap speaks the muted tracks; hold unmutes them all. Hidden, inactive and master tracks, and tracks muted only by another track's solo, are left out.", .muted, Wording(none: NoTracks.muted, heading: "Muted:"),
                  reset: Reset(suspendsGroups: true, verb: "unmute", partly: "Unmuted", done: "unmuted all tracks.")),
        flagCommand("floTools.speakInputMonitorEnabledTracksDisableInputMonitorOnAllTracks", "Speak Input Monitor-Enabled Tracks, Disable Input Monitor on All Tracks", key: "Opt+Shift+K", "Tap speaks the audio tracks with input monitoring on; hold turns it off on all of them. Hidden and inactive tracks are left out.", .inputMonitored, Wording(none: "No track has input monitor on", heading: "Input on:"),
                  reset: Reset(suspendsGroups: false, verb: "turn off input monitor on", partly: "Turned off input monitor on", done: "Turned Off Input Monitor for all tracks")),
        recordArmed,
        flagCommand("floTools.speakRecordSafeTracks", "Speak Record Safe Tracks", key: "Opt+Shift+Cmd+R", "Speaks the shown, active tracks that are record safe.", .recordSafe, Wording(none: "No tracks are disarmed safe.", heading: "Disarmed safe:")),
        flagCommand("floTools.speakSoloSafeTracks", "Speak Solo Safe Tracks", key: "Opt+Shift+Cmd+S", "Speaks the shown, active tracks that are solo safe.", .soloSafe, Wording(none: "No tracks are solo safe.", heading: "Solo safe:")),
        Command("floTools.speakTracksWith0DbLevel", "Speak Tracks with 0 dB Level", summary: "Speaks the shown tracks whose peak hold reached 0 dB or more. MIDI tracks are left out.", scope: .anyProToolsWindow, triggers: [.key("Opt+Shift+0")]) { _ in
            try await speakTracksAt0dB()
        },
        Command("floTools.speakSelectedTracksDeselectAllTracks", "Speak Selected Tracks, Deselect All Tracks", summary: "Tap speaks the selected tracks; hold deselects them all.", scope: .anyProToolsWindow, triggers: [.key("Opt+Shift+L")], tap: { _ in
            try await speak(.trackList(.selected, on: true), Wording(none: NoTracks.selected, heading: "selected."))
        }, hold: { _ in
            try await deselectAll()
        }),
        frozenTracks,
        Command("floTools.speakRedAndOrangeDelays", "Speak Red and Orange Delays", summary: "Speaks the shown tracks whose delay is red, which means it exceeds the delay compensation limit, then the orange ones, which have the longest delay.", scope: .anyProToolsWindow, triggers: [.key("Opt+Shift+Y")]) { _ in
            let app = try ProToolsApp.running()
            try await app.requireDelayCompensationOn()
            let overview = try await InspectorDelay.fromMixWindow(app, otherwise: .notFound("the delay compensation of the tracks")) { try await app.delayOverview() }
            try await VoiceOver.say(InspectorDelay.viewText(turnedOn: overview.turnedOn) + delayText(overview.value))
        },
        visibilityCommand("floTools.speakHiddenTracksShowTrackListPopUpMenu", "Speak Hidden Tracks, Show Track List Pop-up Menu", which: "hidden", key: "Opt+Shift+H", shown: false, Wording(none: NoTracks.hidden, heading: "Hidden:")),
        visibilityCommand("floTools.speakShownTracksShowTrackListPopUpMenu", "Speak Shown Tracks, Show Track List Pop-up Menu", which: "shown", key: "Opt+Shift+W", shown: true, Wording(none: NoTracks.shown, heading: "Shown:")),
    ] }

    /// Speak Hidden Tracks and Speak Shown Tracks: a tap speaks the tracks whose Track List show button is `shown`, a hold opens the Track List menu.
    @MainActor
    private static func visibilityCommand(_ id: CommandID, _ name: String, which: String, key: String, shown: Bool, _ wording: Wording) -> Command {
        Command(id, name, summary: "Tap speaks the \(which) tracks; hold opens the Track List menu.", scope: .anyProToolsWindow, triggers: [.key(key)], tap: { _ in
            try await speak(.trackList(.shown, on: shown), wording)
        }, hold: { _ in
            try await ProToolsApp.running().mixWindow().openTrackListMenu()
        })
    }

    // MARK: Speaking a list of tracks

    /// What a report says. `heading` follows the number of tracks, for example "2 Soloed: Kick - Audio. Snare - Audio. ".
    struct Wording: Sendable {
        let none: String
        let heading: String
    }

    /// The JXA text: "<count> <heading> " and each name with ". ", where a name's trailing "Track " is dropped, so "Kick - Audio Track " is spoken "Kick - Audio". The JXA versions differed in whether that cleanup matched; here it is the same for all.
    static func message(names: [String], _ wording: Wording) -> String {
        guard !names.isEmpty else { return wording.none }
        return "\(names.count) \(wording.heading) " + list(names)
    }

    static func list(_ names: [String]) -> String {
        SpokenList.sentences(names).replacingOccurrences(of: " Track . ", with: ". ")
    }

    // MARK: Strip flags

    /// What a hold does: set the flag off on every track that has it.
    struct Reset: Sendable {
        /// Solo and mute suspend the mix groups meanwhile, as the JXA did, so one click does not change a whole group.
        let suspendsGroups: Bool
        /// What failed on a track whose flag stayed on, for example "unsolo" in "Could not unsolo Kick."
        let verb: String
        /// Starts the report of a run that failed part way, for example "Unsoloed 2 of 5 tracks".
        let partly: String
        /// Spoken when every track was handled.
        let done: String
    }

    @MainActor
    private static func flagCommand(_ id: CommandID, _ name: String, key: String, _ summary: String, _ flag: TrackFlag, _ wording: Wording, reset: Reset? = nil) -> Command {
        let speak: CommandBody = { _ in try await TrackStatus.speak(.strips(flag, on: true), wording) }
        guard let reset else {
            return Command(id, name, summary: summary, scope: .anyProToolsWindow, triggers: [.key(key)], body: speak)
        }
        return Command(id, name, summary: summary, scope: .anyProToolsWindow, triggers: [.key(key)], tap: speak, hold: { _ in
            try await resetAll(flag, reset)
            try await VoiceOver.say(reset.done)
        })
    }

    static func speak(_ tracks: TrackQuery, _ wording: Wording) async throws {
        let names = try await ProToolsApp.running().names(tracks)
        try await VoiceOver.say(message(names: names, wording))
    }

    /// Record arm has two extra cases: armed tracks can be hidden, which only the Edit window's record status shows, as the JXA checked. The JXA disarmed in a loop until that status cleared, which never ended while a hidden track was armed; this disarms the shown tracks once and says when hidden ones stay armed.
    @MainActor
    private static var recordArmed: Command {
        Command("floTools.speakRecordEnabledTracksDisarmAllRecordEnabledTracks", "Speak Record-Enabled Tracks, Disarm All Record-Enabled Tracks", summary: "Tap speaks the record-armed tracks, and says when only hidden tracks are armed; hold disarms the shown tracks, and says when hidden tracks stay armed.", scope: .anyProToolsWindow, triggers: [.key("Opt+Shift+R")], tap: { _ in
            let proTools = try ProToolsApp.running()
            let names = try await proTools.names(.strips(.recordArmed, on: true))
            try await VoiceOver.say(names.isEmpty ? noArmedTracksText(proTools) : message(names: names, armed))
        }, hold: { _ in
            let reset = Reset(suspendsGroups: false, verb: "disarm", partly: "Disarmed", done: "Disarmed all tracks.")
            try await resetAll(.recordArmed, reset)
            let hiddenStillArmed = try await ProToolsApp.running().hasArmedTracks()
            try await VoiceOver.say(hiddenStillArmed ? "Disarmed all shown tracks. Some hidden tracks are still armed." : reset.done)
        })
    }

    /// The armed-tracks report. Its empty case is `noArmedTracksText`, which also checks hidden tracks.
    static let armed = Wording(none: NoTracks.armed, heading: "Armed:")

    /// For an empty list of armed tracks: whether hidden tracks are armed.
    static func noArmedTracksText(_ proTools: ProToolsApp) async throws -> String {
        try await proTools.hasArmedTracks() ? "Some tracks are armed." : NoTracks.armed
    }

    /// Turns `flag` off on every track that has it, folders last, as the JXA did for solo. Each track is checked again before its click, because a click on a folder or a grouped track can change others, and the click waits for the button to change before the next one. A track whose state stays on stops the loop with `FloError.couldNot`. Mix groups are suspended meanwhile if `reset` says so, and resumed however the loop ends: done, failed or cancelled. A failure part way says how far it got.
    static func resetAll(_ flag: TrackFlag, _ reset: Reset) async throws {
        let proTools = try ProToolsApp.running()
        let mix = try await proTools.mixWindow()
        let tracks = try await mix.tracks(flag, on: true)
        try await resetAll(tracks, reset, proTools: proTools, mix: mix) { try await $0.set(flag, to: false) }
    }

    private static func resetAll(_ tracks: [TrackStrip], _ reset: Reset, proTools: ProToolsApp, mix: MixWindow? = nil, clear: (TrackStrip) async throws -> Bool) async throws {
        let ordered = tracks.filter { $0.kind != .folder } + tracks.filter { $0.kind == .folder }
        let suspendGroups = reset.suspendsGroups && !ordered.isEmpty ? try await mix?.hasActiveGroups() == true : false
        // `defer` cannot await, so the loop's error is kept and thrown after the groups are resumed.
        var handled = 0
        var loopError: (any Error)?
        var groupsSuspended = false
        do {
            if suspendGroups, let mix {
                do {
                    try await proTools.setGroups(suspended: true, in: mix)
                } catch {
                    // The command was sent but not confirmed. Resume only groups that read as suspended: Cmd+Shift+G switches, so resuming blindly could suspend them.
                    groupsSuspended = (try? await mix.hasActiveGroups()) == false
                    throw error
                }
                groupsSuspended = true
            }
            var progress = ProgressTicker()
            for track in ordered {
                // A stop request ends the loop between clicks.
                try Task.checkCancellation()
                // Only count a track once Pro Tools confirms the change.
                guard try await clear(track) else { throw FloError.couldNot("\(reset.verb) \(track.name)") }
                handled += 1
                await progress.tick()
            }
        } catch {
            loopError = error
        }
        if groupsSuspended, let mix {
            do {
                try await proTools.setGroups(suspended: false, in: mix)
            } catch {
                // The loop's error is what the user hears; this one goes to the log.
                if loopError == nil { loopError = error } else { Log.error(.engine, "after a failed attempt to \(reset.verb) tracks: \(error)") }
            }
        }
        if let loopError {
            if let cause = loopError as? FloError, handled > 0 {
                throw FloError.incomplete(done: "\(reset.partly) \(handled) of \(ordered.count) tracks", cause: cause)
            }
            throw loopError
        }
        // A stop request during the last click must not be announced as success.
        try Task.checkCancellation()
    }

    @MainActor
    private static var frozenTracks: Command {
        let wording = Wording(none: NoTracks.frozen, heading: "Frozen:")
        return Command("floTools.speakShownFrozenTracks", "Speak Shown Frozen Tracks, Unfreeze All Shown Tracks", summary: "Tap speaks the shown frozen tracks. Hold unfreezes all shown tracks. Both say how many shown tracks are too short in the Edit window to show their freeze state.", scope: .anyProToolsWindow, triggers: [.key("Opt+Shift+F")], tap: { _ in
            let scan = try await ProToolsApp.running().shownFrozenTracks()
            try await VoiceOver.say(frozenText(message(names: scan.frozen.map(\.name), wording), unreadable: scan.unreadable))
        }, hold: { _ in
            let proTools = try ProToolsApp.running()
            let scan = try await proTools.shownFrozenTracks()
            let reset = Reset(suspendsGroups: false, verb: "unfreeze", partly: "Unfroze", done: "Unfroze all shown tracks.")
            try await resetAll(scan.frozen, reset, proTools: proTools) { try await $0.unfreeze() }
            let done = scan.frozen.isEmpty ? wording.none : scan.unreadable == 0 ? reset.done : "Unfroze \(scan.frozen.count) \(scan.frozen.count == 1 ? "track" : "tracks")."
            try await VoiceOver.say(frozenText(done, unreadable: scan.unreadable))
        })
    }

    /// Adds how many shown tracks had no freeze button to read (owner's wording, 2026-11-25), so a frozen Small track is not passed over in silence.
    static func frozenText(_ text: String, unreadable: Int) -> String {
        guard unreadable > 0 else { return text }
        return "\(text.trimmingCharacters(in: .whitespaces)) Frozen controls not shown in \(unreadable) \(unreadable == 1 ? "track" : "tracks")."
    }

    // MARK: Delay

    /// Red comes first, because those tracks are not compensated and play out of time.
    static func delayText(_ overview: DelayOverview) -> String {
        func sentence(_ color: String, _ entries: [DelayOverview.Entry]) -> String {
            guard !entries.isEmpty else { return "No \(color) tracks." }
            let tracks = entries.map { entry in
                let name = list([entry.track]).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                return entry.delay.map { "\(name), delay \($0)" } ?? name
            }
            // The comma makes VoiceOver pause before the first name (asked for in testing, 2026-12-28).
            return "\(count(entries.count)) \(color) \(entries.count == 1 ? "track" : "tracks"), \(tracks.joined(separator: ". "))."
        }
        let text = "\(sentence("red", overview.red)) \(sentence("orange", overview.orange))"
        guard overview.unread > 0 else { return text }
        return "\(text) Could not read \(overview.unread) \(overview.unread == 1 ? "track" : "tracks")."
    }

    /// "One", "Two" and so on. VoiceOver's voice makes no pause at a full stop before a digit: "No red tracks. 1 orange" sounded the same as without the full stop (measured with Samantha, 2026-12-28).
    private static func count(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "en_US")
        let words = formatter.string(from: number as NSNumber) ?? String(number)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    // MARK: 0 dB

    /// Tracks whose peak hold reached 0 dB or more. MIDI tracks have no audio meter and are left out, as in the JXA.
    static func speakTracksAt0dB() async throws {
        let names = try await tracksAt0dB()
        // The JXA said "reched"; corrected.
        try await VoiceOver.say(names.isEmpty ? "No track reached 0db level." : "0db on: " + list(names))
    }

    @AccessibilityActor
    private static func tracksAt0dB() throws -> [String] {
        try ProToolsApp.running().mixWindow().trackStrips().filter { strip in
            guard strip.kind != .midi else { return false }
            return try strip.peakDecibels().map { $0 >= 0 } ?? false
        }.map(\.name)
    }

    // MARK: Track List

    /// Deselects each selected track in the Track List, after expanding the list if it is collapsed, as the JXA did. Pro Tools may take a moment to show the change, so the check waits briefly; a track still selected after it is a failure.
    @AccessibilityActor
    static func deselectAll() async throws {
        let mix = try ProToolsApp.running().mixWindow()
        try mix.expandTrackList()
        let list = try mix.trackList()
        for row in try list.rows(.selected, on: true) {
            try Task.checkCancellation()
            try row.toggle(.selected)
        }
        let stillSelected = try await ProToolsUpdate.reading(changedFrom: true) { try !list.selectedNames().isEmpty }
        // The JXA said "Please expand track list table." here, but the list was just expanded, so the cause is unknown.
        guard !stillSelected else { throw FloError.couldNot("deselect all tracks") }
        try await VoiceOver.say("Deselected All Tracks.")
    }
}

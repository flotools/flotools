import Foundation
import FloEngine
import FloProTools
import FloSystem

/// The track lists: each shows the tracks in one state in a chooser, with an action when the state can be changed, for example Muted Tracks unmutes the chosen tracks. "List Tracks with Flo Tools" (Ctrl+Opt+Shift+L) offers them in a chooser, as the KM version showed them in a palette. The lists are chooser choices, including the frozen-track list added in Swift.
enum TrackLists {
    /// One track state and the action offered for its chosen tracks.
    struct Listing: Sendable {
        let name: String
        /// The listed tracks.
        let source: TrackQuery
        /// Spoken instead of opening an empty list.
        let none: Empty
        /// Follows the number of tracks in the window title, for example "3 Muted".
        let heading: String
        let prompt: String
        let action: Action
        var okTitle: String { action.title }
    }

    enum Action: Sendable, Equatable {
        case change(String)
        case readOnly

        var title: String {
            switch self {
            case .change(let title): title
            case .readOnly: "Close"
            }
        }
    }

    /// What an empty list says.
    enum Empty: Sendable {
        case says(String)
        /// `TrackStatus.noArmedTracksText`, which also tells when only hidden tracks are armed.
        case armedCheck
    }

    static let listings: [Listing] = [
        Listing(name: "Auto-Enabled DSP Tracks", source: .dsp(.automaticallyEnabled), none: .says("No shown tracks have automatically enabled DSP."), heading: "Auto-Enabled DSP", prompt: "DSP is automatically enabled on these tracks because of routing.", action: .readOnly),
        Listing(name: "DSP Safe Tracks", source: .dsp(.safe), none: .says("No shown tracks are in DSP Safe mode."), heading: "DSP Safe", prompt: "These tracks are in DSP Safe mode.", action: .readOnly),
        Listing(name: "DSP Tracks", source: .dsp(.enabled), none: .says("No shown tracks have explicitly enabled DSP."), heading: "DSP", prompt: "Choose tracks to toggle DSP mode.", action: .change("Toggle DSP")),
        Listing(name: "Frozen Tracks", source: .shownFrozen, none: .says(NoTracks.frozen), heading: "Frozen", prompt: "Choose tracks to unfreeze.", action: .change("Unfreeze")),
        Listing(name: "Hidden Tracks", source: .trackList(.shown, on: false), none: .says(NoTracks.hidden), heading: "hidden", prompt: "Choose tracks to show.", action: .change("Show")),
        Listing(name: "Input Monitor-Disabled Tracks", source: .strips(.inputMonitored, on: false), none: .says("No tracks are input monitor disabled."), heading: "input monitor Disabled", prompt: "Choose tracks to enable input monitor.", action: .change("Enable Input Monitor")),
        Listing(name: "Input Monitor-Enabled Tracks", source: .strips(.inputMonitored, on: true), none: .says("No tracks are input monitor enabled."), heading: "Input Monitor Enabled.", prompt: "Choose tracks to disable input monitor.", action: .change("Disable Input Monitor")),
        Listing(name: "Muted Tracks", source: .strips(.muted, on: true), none: .says(NoTracks.muted), heading: "Muted", prompt: "Choose tracks to unmute.", action: .change("Unmute")),
        Listing(name: "Native Tracks", source: .dsp(.native), none: .says("No shown tracks are in Native mode."), heading: "Native", prompt: "These tracks are in Native mode.", action: .readOnly),
        // The JXA put "<n> disarmed. Choose tracks to arm." in the prompt, with no title or OK name, and spoke nothing for an empty list; this follows the other lists.
        Listing(name: "Record-Disabled Tracks", source: .strips(.recordArmed, on: false), none: .says("No tracks are disarmed."), heading: "disarmed", prompt: "Choose tracks to arm.", action: .change("Arm")),
        Listing(name: "Record-Enabled Tracks", source: .strips(.recordArmed, on: true), none: .armedCheck, heading: "armed", prompt: "Choose tracks to disarm.", action: .change("Disarm")),
        Listing(name: "Selected Tracks", source: .trackList(.selected, on: true), none: .says(NoTracks.selected), heading: "Selected", prompt: "Choose tracks to deselect.", action: .change("Deselect")),
        Listing(name: "Shown Tracks", source: .trackList(.shown, on: true), none: .says(NoTracks.shown), heading: "Shown", prompt: "Choose tracks to hide.", action: .change("Hide")),
        Listing(name: "Soloed Tracks", source: .strips(.soloed, on: true), none: .says(NoTracks.soloed), heading: "Soloed", prompt: "Choose tracks to unsolo.", action: .change("Unsolo")),
        // The JXA showed the list but did not mute the chosen tracks; this mutes them.
        Listing(name: "Unmuted Tracks", source: .strips(.muted, on: false), none: .says("No tracks are unmuted."), heading: "Unmuted", prompt: "Choose tracks to mute.", action: .change("Mute")),
        Listing(name: "Unselected Tracks", source: .trackList(.selected, on: false), none: .says("No tracks are unselected."), heading: "Unselected", prompt: "Choose tracks to select.", action: .change("Select")),
        Listing(name: "Unsoloed Tracks", source: .strips(.soloed, on: false), none: .says("No tracks are unsoloed."), heading: "Unsoloed", prompt: "Choose tracks to solo.", action: .change("Solo")),
    ]

    @MainActor
    static var commands: [Command] { [chooseList] }

    /// The KM version spoke "Choose what to list.", paused 1 s and showed a palette. The chooser shows the same prompt above its list instead; VoiceOver reads it on moving there, not when the window opens (owner's choice, 2026-12-07).
    @MainActor
    private static var chooseList: Command {
        Command("floTools.listTracksWithFloTools", "List Tracks with Flo Tools", summary: "Lists tracks by state, including Native, DSP, DSP Safe, Auto-Enabled DSP and frozen tracks. The second chooser offers actions such as Toggle DSP or Unfreeze. The Native, DSP Safe and Auto-Enabled DSP lists are read-only.", scope: .anyProToolsWindow, triggers: [.key("Ctrl+Opt+Shift+L")]) { _ in
            // Looked up while Pro Tools is in front. Right after a chooser closes, macOS can briefly report no running Pro Tools while the front app changes (checked live 2026-11-03: 3 of 19 runs said "Could not find Pro Tools.").
            let proTools = try ProToolsApp.running()
            let request = Chooser.Request(title: "List Tracks with Flo Tools", prompt: "Choose what to list.", items: listings.map(\.name), okTitle: "List", allowsMultipleSelection: false)
            guard let chosen = await Chooser.choose(request).first else { return }
            Log.info(.engine, "chose \(listings[chosen].name)")
            // The first chooser gives the focus back to Pro Tools. The second opens only once Pro Tools has it, so the two focus changes cannot cross. Keeping the focus with Flo Tools between the choosers left the second one on screen without the focus (macOS 27.2, 5 of 5 runs, 2026-12-07).
            try await proTools.waitUntilFront()
            try await show(listings[chosen], in: proTools)
        }
    }

    /// Shows the listed tracks in a chooser and changes the chosen ones, or says there are none.
    static func show(_ listing: Listing, in proTools: ProToolsApp) async throws {
        let names = try await proTools.names(listing.source)
        guard !names.isEmpty else {
            let text = switch listing.none {
            case .says(let text): text
            case .armedCheck: try await TrackStatus.noArmedTracksText(proTools)
            }
            try await VoiceOver.say(text)
            return
        }
        let request = Chooser.Request(title: "\(names.count) \(listing.heading)", prompt: listing.prompt, items: names.map(displayName), okTitle: listing.okTitle, allowsMultipleSelection: listing.action != .readOnly)
        let indices = await Chooser.choose(request)
        guard case .change = listing.action else { return }
        let chosen = indices.map { names[$0] }
        try Task.checkCancellation()
        guard !chosen.isEmpty else { return }
        let unchanged = try await proTools.change(chosen, outOf: listing.source)
        // The JXA did not check; a track Pro Tools refused, such as one without an input to arm, is named rather than passed over in silence.
        guard unchanged.isEmpty else { throw FloError.couldNot(unchangedText(listing, unchanged)) }
    }

    /// For example "arm: Kick - Audio Track, Snare - Audio Track", after "Could not".
    static func unchangedText(_ listing: Listing, _ names: [String]) -> String {
        listing.okTitle.lowercased() + ": " + names.map(displayName).joined(separator: ", ")
    }

    /// Without the trailing space Pro Tools puts after "Track".
    static func displayName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces)
    }
}

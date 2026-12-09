import FloEngine
import FloProTools
import FloSystem

enum TrackMovement {
    @MainActor
    static var commands: [Command] { [
        command(.earlier, id: "tracks.moveEarlier", name: "Move Selected Tracks Up or Left", key: "Ctrl+Shift+Cmd+P"),
        command(.later, id: "tracks.moveLater", name: "Move Selected Tracks Down or Right", key: "Ctrl+Shift+Cmd+;"),
        moveBefore,
    ] }

    @MainActor
    private static func command(_ direction: TrackMoveDirection, id: CommandID, name: String, key: String) -> Command {
        Command(id, name,
                summary: "Moves selected tracks one position \(direction == .earlier ? "earlier" : "later") in the Track List, including hidden tracks and folders, and speaks the result. Nonadjacent selections gather into one block; folders carry their members, and folder membership follows native dragging.",
                scope: .windows([.mix, .edit]), triggers: [.key(key)]) { run in
            try await Keyboard.waitForModifiersReleased()
            let result = try await ProToolsApp.running().moveSelectedTracks(direction)
            try await VoiceOver.say(text(result, direction: direction, inMix: run.context.proToolsWindowKind == .mix))
        }
    }

    @MainActor
    private static var moveBefore: Command {
        Command("tracks.moveBefore", "Move Selected Tracks Before",
                summary: "Opens a searchable Track List and moves the selected tracks immediately before the chosen track. Speaks the result after verifying the new order.",
                scope: .windows([.mix, .edit]), triggers: [.key("Ctrl+Opt+Shift+Cmd+P")]) { _ in
            try await Keyboard.waitForModifiersReleased()
            let proTools = try ProToolsApp.running()
            let destinations = try await proTools.trackMoveDestinations()
            guard destinations.hasSelection else {
                try await VoiceOver.say(NoTracks.selected)
                return
            }
            let names = destinations.names
            guard !names.isEmpty else {
                try await VoiceOver.say("No other tracks to move before.")
                return
            }
            let request = Chooser.Request(title: "Move Selected Tracks Before",
                                          prompt: "Choose the track to move before.",
                                          items: names.map(TrackLists.displayName),
                                          okTitle: "Move", allowsMultipleSelection: false,
                                          searchLabel: "Search destination tracks")
            guard let index = await Chooser.choose(request).first else { return }
            try await proTools.waitUntilFront()
            try await Keyboard.waitForModifiersReleased()
            let destination = names[index]
            let result = try await destinations.move(before: destination)
            let name = TrackLists.displayName(destination)
            switch result {
            case .noSelection: try await VoiceOver.say(NoTracks.selected)
            case .atBoundary: try await VoiceOver.say("The selected tracks are already before \(name).")
            case .moved(let count, _):
                try await VoiceOver.say("Moved \(count) \(count == 1 ? "track" : "tracks") before \(name).")
            }
        }
    }

    static func text(_ result: TrackMoveResult, direction: TrackMoveDirection, inMix: Bool) -> String {
        switch result {
        case .noSelection: return NoTracks.selected
        case .atBoundary:
            return direction == .earlier
                ? "The first selected track is already at the beginning of the Track List."
                : "The last selected track is already at the end of the Track List."
        case .moved(let count, let position):
            let movement = inMix ? (direction == .earlier ? "left" : "right") : (direction == .earlier ? "up" : "down")
            return "Moved \(count) \(count == 1 ? "track" : "tracks") \(movement), position \(position)."
        }
    }
}

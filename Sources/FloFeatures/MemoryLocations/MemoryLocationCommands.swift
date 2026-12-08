import Foundation
import FloEngine
import FloProTools
import FloSystem

enum MemoryLocationCommands {
    @MainActor
    static var search: Command {
        Command("markers.search", "Search and Recall Memory Locations", summary: "Filters markers, selections and General Properties as you type. Results include number, type, comment and any timeline position or range in the Main Counter format, followed by saved settings. Return recalls the selected Memory Location.", scope: .sessionWindow, triggers: [.key("Opt+Keypad Enter")]) { _ in
            let proTools = try ProToolsApp.running()
            guard try await proTools.permitsSessionCommands() else { return }
            let search = try await MemoryLocationSearch.open(in: proTools)
            let results = search.results
            guard !results.isEmpty else {
                try await VoiceOver.say("No Memory Locations in this session.")
                return
            }
            try await proTools.waitUntilFront()
            guard try await proTools.permitsSessionCommands() else { return }
            let request = Chooser.Request(title: "Search and Recall Memory Locations", prompt: "Memory Locations", items: results.map(row), okTitle: "Recall", allowsMultipleSelection: false, searchLabel: "Search Memory Locations")
            guard let selected = await Chooser.choose(request).first else { return }
            try await proTools.waitUntilFront()
            guard try await proTools.permitsSessionCommands() else { return }
            try await search.recall(results[selected].location)
        }
    }

    static func row(_ entry: MemoryLocationSearch.Result) -> String {
        let location = entry.location
        var result = switch location.kind {
        case .marker: "\(location.name), marker \(location.number)"
        case .selection: "\(location.name), selection \(location.number)"
        default: "\(location.name), Memory Location \(location.number), General Properties"
        }
        if let comment = location.comments, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result += ". Comment: \(comment)"
        }
        if let start = entry.position, !start.isEmpty {
            if let end = entry.endPosition, !end.isEmpty {
                result += ". From \(start) to \(end)"
            } else {
                result += ". Position: \(start)"
            }
        }
        if let properties = location.generalProperties {
            let settings = savedSettings.compactMap { flag, name in
                properties[keyPath: flag] == true ? name : nil
            }
            if !settings.isEmpty {
                result += ". Recalls " + settings.joined(separator: ", ")
            }
        }
        return result
    }

    private static var savedSettings: [(KeyPath<SessionMemoryLocation.GeneralProperties, Bool?>, String)] { [
        (\.trackVisibility, "track show/hide"),
        (\.trackHeights, "track heights"),
        (\.zoomSettings, "zoom"),
        (\.prePostRollTimes, "pre-roll and post-roll times"),
        (\.groupEnables, "enabled groups"),
        (\.windowConfiguration, "window configuration"),
    ] }
}

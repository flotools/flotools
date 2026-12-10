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
            let request = Chooser.Request(title: "Search and Recall Memory Locations", prompt: "Memory Locations", items: results.map { row($0) }, okTitle: "Recall", allowsMultipleSelection: false,
                                          searchLabel: "Search Memory Locations",
                                          searchItems: results.map { row($0, presentation: .search) })
            guard let selected = await Chooser.choose(request).first else { return }
            try await proTools.waitUntilFront()
            guard try await proTools.permitsSessionCommands() else { return }
            try await search.recall(results[selected].location)
        }
    }

    enum RowPresentation { case display, search }

    static func row(_ entry: MemoryLocationSearch.Result, presentation: RowPresentation = .display) -> String {
        func timestamp(_ position: String) -> String {
            guard presentation == .display, entry.usesMinutesSeconds else { return position }
            return minutesAndSecondsWithUnits(position) ?? position
        }

        let location = entry.location
        var result = switch location.kind {
        case .marker: "\(location.name), marker \(location.number)"
        case .selection: "\(location.name), selection \(location.number)"
        default: "\(location.name), Memory Location \(location.number), General Properties"
        }
        if let comment = location.comments, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result += ". \(comment)"
        }
        if let start = entry.position, !start.isEmpty {
            if let end = entry.endPosition, !end.isEmpty {
                result += ". From \(timestamp(start)) to \(timestamp(end))"
            } else {
                result += ". \(timestamp(start))"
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

    private static func minutesAndSecondsWithUnits(_ value: String) -> String? {
        let negative = value.hasPrefix("-")
        let fields = (negative ? value.dropFirst() : value[...]).split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2, isDigits(fields[0]), let minutes = UInt64(fields[0]) else { return nil }

        let secondsFields = fields[1].split(separator: ".", omittingEmptySubsequences: false)
        guard secondsFields.count <= 2, let wholeSeconds = secondsFields.first,
              isDigits(wholeSeconds), let seconds = UInt64(wholeSeconds), seconds < 60 else { return nil }
        let fraction = secondsFields.count == 2 ? secondsFields[1] : nil
        if let fraction, !isDigits(fraction) { return nil }

        let sign = negative ? "minus " : ""
        let decimal = fraction.map { "." + $0 } ?? ""
        let minuteUnit = minutes == 1 ? "minute" : "minutes"
        let secondUnit = seconds == 1 && (fraction?.allSatisfy { $0 == "0" } ?? true) ? "second" : "seconds"
        return "\(sign)\(minutes) \(minuteUnit), \(seconds)\(decimal) \(secondUnit)"
    }

    private static func isDigits(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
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

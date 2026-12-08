import Foundation
import FloEngine
import FloProTools
import FloSystem

enum MarkerCommands {
    @MainActor
    static var search: Command {
        Command("markers.search", "Find and Jump to Marker", summary: "Filters session markers as you type. Results include the marker number, comment and timeline position. Return jumps to the selected marker.", scope: .mixOrEdit, triggers: [.key("Opt+Keypad Enter")]) { _ in
            let proTools = try ProToolsApp.running()
            let search = try await MarkerSearch.open(in: proTools)
            let markers = search.markers
            guard !markers.isEmpty else {
                try await VoiceOver.say("No markers in this session.")
                return
            }
            try await proTools.waitUntilFront()
            let request = Chooser.Request(title: "Find Marker", prompt: "Markers", items: markers.map(row), okTitle: "Jump", allowsMultipleSelection: false, searchLabel: "Search markers")
            guard let selected = await Chooser.choose(request).first else { return }
            try await proTools.waitUntilFront()
            try await search.recall(markers[selected])
        }
    }

    private static func row(_ marker: SessionMarker) -> String {
        var result = "\(marker.name), marker \(marker.number)"
        if let comments = marker.comments, !comments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result += ". Comment: \(comments)"
        }
        if let time = marker.startTime, !time.isEmpty {
            result += ". Position: \(time)"
        }
        return result
    }
}

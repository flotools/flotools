import Foundation
import Testing
@testable import FloProTools
@testable import FloFeatures

struct PTSLMessageTests {
    @Test func readsTheCompletedResponseAfterProgress() throws {
        let body = Data(#"{"memory_locations":[]}"#.utf8)
        let progress = response(command: 69, status: 2)
        let completed = response(command: 69, status: 3, body: body)
        #expect(try PTSLMessage.completedResponse(progress + completed, command: 69) == body)
    }

    @Test func rejectsAnUnrelatedOrTruncatedResponse() {
        let completed = response(command: 69, status: 3)
        #expect(throws: (any Error).self) { try PTSLMessage.completedResponse(completed, command: 84) }
        #expect(throws: (any Error).self) { try PTSLMessage.completedResponse(completed.dropLast(), command: 69) }
    }

    private func response(command: UInt64, status: UInt64, body: Data = Data()) -> Data {
        let header = PTSLMessage.integer(2, command) + PTSLMessage.integer(3, status)
        let payload = PTSLMessage.bytes(1, header) + PTSLMessage.bytes(2, body)
        return Data([0, 0, 0, 0, UInt8(payload.count)]) + payload
    }
}

struct MarkerTimeTests {
    @Test(arguments: [
        ("BarsBeats", "TLType_BarsBeats"),
        ("TOOptions_MinSecs", "TLType_MinSecs"),
        ("TLType_TimeCode", "TLType_TimeCode"),
        ("FeetFrames", "TLType_FeetFrames"),
        ("Samples", "TLType_Samples"),
    ])
    func acceptsCurrentAndLegacyCounterFormats(setting: String, scriptingType: String) {
        #expect(MemoryLocationSearch.PositionFormat(setting: setting)?.scriptingType == scriptingType)
    }

    @Test func formatsSamplesInProToolsMinutesAndSeconds() {
        #expect(MemoryLocationSearch.minutesAndSeconds(samples: 345_228, sampleRate: 44_100) == "0:07.828")
        #expect(MemoryLocationSearch.minutesAndSeconds(samples: 44_099, sampleRate: 44_100) == "0:00.999")
        #expect(MemoryLocationSearch.minutesAndSeconds(samples: 2_880_000, sampleRate: 48_000) == "1:00.000")
        #expect(MemoryLocationSearch.minutesAndSeconds(samples: -48_000, sampleRate: 48_000) == "-0:01.000")
    }
}

struct MemoryLocationKindTests {
    @Test(arguments: [
        ("TP_Marker", SessionMemoryLocation.Kind.marker),
        ("TP_Selection", SessionMemoryLocation.Kind.selection),
        ("TP_None", SessionMemoryLocation.Kind.generalProperties),
    ])
    func decodesNativeMemoryLocationKinds(raw: String, kind: SessionMemoryLocation.Kind) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = #"{ "number": 7, "name": "Example", "time_properties": "\#(raw)" }"#
        let location = try decoder.decode(SessionMemoryLocation.self, from: Data(json.utf8))
        #expect(location.kind == kind)
    }
}

struct MemoryLocationRowTests {
    @Test func speaksEnabledSettingsAfterThePosition() throws {
        let row = try makeRow(properties: #"{"track_visibility":true,"track_heights":true,"zoom_settings":true,"pre_post_roll_times":true,"group_enables":true,"window_configuration":true}"#)
        #expect(row == "Example, marker 7. Comment: Cue. Position: 0:12.000. Recalls track show/hide, track heights, zoom, pre-roll and post-roll times, enabled groups, window configuration")
    }

    @Test func skipsDisabledAndMissingSettings() throws {
        let row = try makeRow(properties: #"{"track_visibility":false}"#)
        #expect(row == "Example, marker 7. Comment: Cue. Position: 0:12.000")
    }

    private func makeRow(properties: String) throws -> String {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = #"{ "number": 7, "name": "Example", "comments": "Cue", "time_properties": "TP_Marker", "general_properties": \#(properties) }"#
        let location = try decoder.decode(SessionMemoryLocation.self, from: Data(json.utf8))
        return MemoryLocationCommands.row(.init(location: location, position: "0:12.000", endPosition: nil))
    }
}

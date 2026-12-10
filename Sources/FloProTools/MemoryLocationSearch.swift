import FloSystem
import Foundation

/// A saved marker, selection or set of general properties returned by GetMemoryLocations.
public struct SessionMemoryLocation: Decodable, Equatable, Sendable {
    public let number: Int
    public let name: String
    fileprivate let startTime: String?
    fileprivate let endTime: String?
    public let comments: String?
    public let generalProperties: GeneralProperties?
    private let timeProperties: String?

    /// The settings this Memory Location recalls, as reported by Pro Tools.
    public struct GeneralProperties: Decodable, Equatable, Sendable {
        public let trackVisibility: Bool?
        public let trackHeights: Bool?
        public let zoomSettings: Bool?
        public let prePostRollTimes: Bool?
        public let groupEnables: Bool?
        public let windowConfiguration: Bool?
    }

    public enum Kind: Sendable {
        case marker, selection, generalProperties
    }

    public var kind: Kind? {
        switch timeProperties {
        case "TP_Marker", "TProperties_Marker", "Marker": .marker
        case "TP_Selection", "TProperties_Selection", "Selection": .selection
        case "TP_None", "TProperties_None", "None": .generalProperties
        default: nil
        }
    }
}

/// One scripting connection for the lifetime of the Memory Location chooser.
public actor MemoryLocationSearch {
    public struct Result: Sendable {
        public let location: SessionMemoryLocation
        public let position: String?
        public let endPosition: String?
        let positionFormat: PositionFormat?

        public var usesMinutesSeconds: Bool { positionFormat == .minutesSeconds }

        init(location: SessionMemoryLocation, position: String?, endPosition: String?, positionFormat: PositionFormat? = nil) {
            self.location = location
            self.position = position
            self.endPosition = endPosition
            self.positionFormat = positionFormat
        }
    }

    private enum Command: UInt64 {
        case getSessionSampleRate = 35
        case getSessionPath = 43
        case getMemoryLocations = 69
        case registerConnection = 70
        case selectMemoryLocation = 84
        case getMainCounterFormat = 102
        case getTimeAsType = 118
    }

    private struct Registration: Decodable { let sessionId: String }
    private struct Session: Decodable {
        struct File: Decodable { let path: String }
        let sessionPath: File
    }
    enum PositionFormat: String, Sendable {
        case barsBeats = "BarsBeats"
        case minutesSeconds = "MinSecs"
        case timecode = "TimeCode"
        case feetFrames = "FeetFrames"
        case samples = "Samples"

        init?(setting: String?) {
            guard let setting else { return nil }
            for prefix in ["TLType_", "TOOptions_"] where setting.hasPrefix(prefix) {
                self.init(rawValue: String(setting.dropFirst(prefix.count)))
                return
            }
            self.init(rawValue: setting)
        }

        var scriptingType: String { "TLType_" + rawValue }
    }

    private struct CounterFormat: Decodable {
        let currentSetting: String?
        let currentType: String?
    }
    private struct SampleRate: Decodable { let sampleRate: String }
    private struct ConvertedTime: Decodable {
        struct Location: Decodable { let location: String }
        let convertedLocation: Location
    }
    private struct Locations: Decodable {
        let memoryLocations: [SessionMemoryLocation]?
    }

    private let connectionID: String
    private let sessionPath: String
    private let proTools: ProToolsApp
    public nonisolated let results: [Result]

    private init(connectionID: String, sessionPath: String, proTools: ProToolsApp, results: [Result]) {
        self.connectionID = connectionID
        self.sessionPath = sessionPath
        self.proTools = proTools
        self.results = results
    }

    public static func open(in proTools: ProToolsApp) async throws -> MemoryLocationSearch {
        try Task.checkCancellation()
        let registration: Registration = try request(.registerConnection, body: [
            "company_name": "Flo Tools", "application_name": "Flo Tools",
        ])
        let connectionID = registration.sessionId
        let path = try currentSession(in: connectionID)
        let locations = try readLocations(in: connectionID)
        let results = try await locations.isEmpty ? [] : timedResults(locations, in: connectionID)
        guard try currentSession(in: connectionID) == path else {
            throw FloError.couldNot("read Memory Locations because the Pro Tools session changed")
        }
        return MemoryLocationSearch(connectionID: connectionID, sessionPath: path, proTools: proTools, results: results)
    }

    public func recall(_ location: SessionMemoryLocation) throws {
        try Task.checkCancellation()
        guard proTools.isRunning,
              try Self.currentSession(in: connectionID) == sessionPath,
              try Self.readLocations(in: connectionID).contains(location),
              try Self.currentSession(in: connectionID) == sessionPath else {
            throw FloError.couldNot("recall the Memory Location because the session or location changed")
        }
        _ = try Self.send(.selectMemoryLocation, body: ["number": location.number], sessionID: connectionID)
    }

    private static func timedResults(_ locations: [SessionMemoryLocation], in sessionID: String) async throws -> [Result] {
        let format = try mainCounterFormat(in: sessionID)
        let sampleRate = try format == .minutesSeconds ? sessionSampleRate(in: sessionID) : nil
        return try await withThrowingTaskGroup(of: (Int, Result).self) { group in
            var results = locations.map { Result(location: $0, position: nil, endPosition: nil) }
            // Bound simultaneous requests so even large sessions leave Pro Tools responsive.
            for (index, location) in locations.enumerated() where location.kind != .generalProperties {
                if index >= 4, let (completedIndex, result) = try await group.next() {
                    results[completedIndex] = result
                }
                try Task.checkCancellation()
                group.addTask {
                    let position = try formatPosition(location.startTime, format: format, sampleRate: sampleRate, sessionID: sessionID)
                    let end = location.kind == .selection ? location.endTime : nil
                    let endPosition = try formatPosition(end, format: format, sampleRate: sampleRate, sessionID: sessionID)
                    return (index, Result(location: location, position: position, endPosition: endPosition, positionFormat: format))
                }
            }
            for try await (index, result) in group {
                results[index] = result
            }
            return results
        }
    }

    private static func mainCounterFormat(in sessionID: String) throws -> PositionFormat {
        do {
            let response: CounterFormat = try request(.getMainCounterFormat, sessionID: sessionID)
            guard let format = PositionFormat(setting: response.currentType) ?? PositionFormat(setting: response.currentSetting) else {
                throw FloError.unexpectedValue("the Pro Tools Main Counter format")
            }
            return format
        } catch let error as FloError {
            Log.info(.engine, "Using Minutes:Seconds for Memory Location positions: \(error)")
            return .minutesSeconds
        }
    }

    private static func sessionSampleRate(in sessionID: String) throws -> Int32 {
        let rate: SampleRate = try request(.getSessionSampleRate, sessionID: sessionID)
        guard let hertz = rate.sampleRate.split(separator: "_").last.flatMap({ Int32($0) }),
              hertz > 0 else {
            throw FloError.unexpectedValue("the Pro Tools session sample rate")
        }
        return hertz
    }

    private static func formatPosition(_ start: String?, format: PositionFormat, sampleRate: Int32?, sessionID: String) throws -> String? {
        try Task.checkCancellation()
        guard let start, !start.isEmpty else { return nil }

        let input: PositionFormat = Int64(start) == nil ? .barsBeats : .samples
        if input == format { return start }
        if let sampleRate, let samples = Int64(start) {
            return minutesAndSeconds(samples: samples, sampleRate: sampleRate)
        }
        do {
            let conversion: ConvertedTime = try request(.getTimeAsType, body: [
                "location": ["location": start, "time_type": input.scriptingType],
                "time_type": format.scriptingType,
            ], sessionID: sessionID)
            return conversion.convertedLocation.location.trimmingCharacters(in: .whitespaces)
        } catch let error as FloError {
            Log.info(.engine, "Could not convert a Memory Location position: \(error)")
            return nil
        }
    }

    /// Matches the Pro Tools Minutes:Seconds ruler, including milliseconds.
    static func minutesAndSeconds(samples: Int64, sampleRate: Int32) -> String {
        let rate = UInt64(sampleRate)
        let count = samples.magnitude
        let wholeSeconds = count / rate
        let milliseconds = count % rate * 1_000 / rate
        let sign = samples < 0 ? "-" : ""
        return sign + "\(wholeSeconds / 60):" + String(format: "%02llu.%03llu", wholeSeconds % 60, milliseconds)
    }

    private static func currentSession(in sessionID: String) throws -> String {
        let session: Session = try request(.getSessionPath, sessionID: sessionID)
        guard !session.sessionPath.path.isEmpty else { throw FloError.notFound("an open Pro Tools session") }
        return session.sessionPath.path
    }

    private static func readLocations(in sessionID: String) throws -> [SessionMemoryLocation] {
        let list: Locations = try request(.getMemoryLocations, body: [
            "pagination_request": ["limit": 0, "offset": 0],
        ], sessionID: sessionID)
        return (list.memoryLocations ?? []).filter { $0.kind != nil }.sorted { $0.number < $1.number }
    }

    private static func request<Response: Decodable>(_ command: Command, body: [String: Any] = [:], sessionID: String? = nil) throws -> Response {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(Response.self, from: send(command, body: body, sessionID: sessionID))
        } catch is DecodingError {
            throw FloError.unexpectedValue("the Pro Tools scripting response")
        }
    }

    /// Pro Tools' loopback service uses cleartext HTTP/2. macOS ships curl with
    /// support for that transport, including gRPC trailers.
    private static func send(_ command: Command, body: [String: Any], sessionID: String?) throws -> Data {
        try Task.checkCancellation()
        var header = PTSLMessage.integer(2, command.rawValue) + PTSLMessage.integer(3, 5)
        if let sessionID { header += PTSLMessage.bytes(4, Data(sessionID.utf8)) }
        let json = try JSONSerialization.data(withJSONObject: body)
        let payload = PTSLMessage.bytes(1, header) + PTSLMessage.bytes(2, json)
        var length = UInt32(payload.count).bigEndian
        let frame = Data([0]) + withUnsafeBytes(of: &length) { Data($0) } + payload

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = [
            "-q", "--noproxy", "*", "--silent", "--fail", "--connect-timeout", "2", "--max-time", "5",
            "--http2-prior-knowledge", "--header", "Content-Type: application/grpc", "--header", "TE: trailers",
            "--data-binary", "@-", "http://127.0.0.1:31416/ptsl.PTSL/SendGrpcRequest",
        ]
        process.standardInput = input
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            throw FloError.couldNot("start the Pro Tools scripting request")
        }
        let writer = input.fileHandleForWriting
        do {
            defer { try? writer.close() }
            try writer.write(contentsOf: frame)
        } catch {
            process.terminate()
            process.waitUntilExit()
            throw FloError.couldNot("send the Pro Tools scripting request")
        }
        let response = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw FloError.couldNot("reach the Pro Tools scripting service") }

        do {
            return try PTSLMessage.completedResponse(response, command: command.rawValue)
        } catch {
            if command == .selectMemoryLocation { throw FloError.couldNot("recall the Memory Location in Pro Tools") }
            throw error
        }
    }
}

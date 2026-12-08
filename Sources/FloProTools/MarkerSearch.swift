import FloSystem
import Foundation

/// A marker returned by GetMemoryLocations. Only marker records are recallable here.
public struct SessionMarker: Decodable, Equatable, Sendable {
    public let number: Int
    public let name: String
    fileprivate let startTime: String?
    public let comments: String?
    private let timeProperties: String?

    fileprivate var isMarker: Bool {
        ["TP_Marker", "TProperties_Marker", "Marker"].contains(timeProperties ?? "")
    }
}

/// One scripting connection for the lifetime of a marker chooser.
public actor MarkerSearch {
    public struct Result: Sendable {
        public let marker: SessionMarker
        public let position: String?
    }

    private enum Command: UInt64 {
        case getSessionSampleRate = 35
        case getSessionPath = 43
        case getMemoryLocations = 69
        case registerConnection = 70
        case selectMemoryLocation = 84
        case getTimeAsType = 118
    }

    private struct Registration: Decodable { let sessionId: String }
    private struct Session: Decodable {
        struct File: Decodable { let path: String }
        let sessionPath: File
    }
    private struct SampleRate: Decodable { let sampleRate: String }
    private struct ConvertedTime: Decodable {
        struct Location: Decodable { let location: String }
        let convertedLocation: Location
    }
    private struct Locations: Decodable {
        let memoryLocations: [SessionMarker]?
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

    public static func open(in proTools: ProToolsApp) async throws -> MarkerSearch {
        try Task.checkCancellation()
        let registration: Registration = try request(.registerConnection, body: [
            "company_name": "Flo Tools", "application_name": "Flo Tools",
        ])
        let connectionID = registration.sessionId
        let path = try currentSession(in: connectionID)
        let markers = try readMarkers(in: connectionID)
        let results = try markers.isEmpty ? [] : timedResults(markers, in: connectionID)
        guard try currentSession(in: connectionID) == path else {
            throw FloError.couldNot("read markers because the Pro Tools session changed")
        }
        return MarkerSearch(connectionID: connectionID, sessionPath: path, proTools: proTools, results: results)
    }

    public func recall(_ marker: SessionMarker) throws {
        try Task.checkCancellation()
        guard proTools.isRunning,
              try Self.currentSession(in: connectionID) == sessionPath,
              try Self.readMarkers(in: connectionID).contains(marker),
              try Self.currentSession(in: connectionID) == sessionPath else {
            throw FloError.couldNot("jump to the marker because the session or marker changed")
        }
        _ = try Self.send(.selectMemoryLocation, body: ["number": marker.number], sessionID: connectionID)
    }

    private static func timedResults(_ markers: [SessionMarker], in sessionID: String) throws -> [Result] {
        let rate: SampleRate = try request(.getSessionSampleRate, sessionID: sessionID)
        guard let hertz = rate.sampleRate.split(separator: "_").last.flatMap({ Int32($0) }),
              hertz > 0 else {
            throw FloError.unexpectedValue("the Pro Tools session sample rate")
        }
        return try markers.map { marker in
            let position: String?
            if let start = marker.startTime, let samples = Int64(start) {
                position = minutesAndSeconds(samples: samples, sampleRate: hertz)
            } else if let start = marker.startTime, !start.isEmpty {
                do {
                    let conversion: ConvertedTime = try request(.getTimeAsType, body: [
                        "location": ["location": start, "time_type": "TLType_BarsBeats"],
                        "time_type": "TLType_MinSecs",
                    ], sessionID: sessionID)
                    position = conversion.convertedLocation.location.trimmingCharacters(in: .whitespaces)
                } catch let error as FloError {
                    Log.info(.engine, "Could not convert a marker position: \(error)")
                    position = nil
                }
            } else {
                position = nil
            }
            return Result(marker: marker, position: position)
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

    private static func readMarkers(in sessionID: String) throws -> [SessionMarker] {
        let list: Locations = try request(.getMemoryLocations, body: [
            "pagination_request": ["limit": 0, "offset": 0],
        ], sessionID: sessionID)
        return (list.memoryLocations ?? []).filter(\.isMarker).sorted { $0.number < $1.number }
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
            if command == .selectMemoryLocation { throw FloError.couldNot("jump to the marker in Pro Tools") }
            throw error
        }
    }
}

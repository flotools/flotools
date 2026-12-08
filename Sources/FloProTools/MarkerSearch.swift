import FloSystem
import Foundation

/// A marker returned by GetMemoryLocations. Only marker records are recallable here.
public struct SessionMarker: Decodable, Equatable, Sendable {
    public let number: Int
    public let name: String
    public let startTime: String?
    public let comments: String?
    private let timeProperties: String?

    fileprivate var isMarker: Bool {
        ["TP_Marker", "TProperties_Marker", "Marker"].contains(timeProperties ?? "")
    }
}

/// One scripting connection for the lifetime of a marker chooser.
public actor MarkerSearch {
    private enum Command: UInt64 {
        case getSessionPath = 43
        case getMemoryLocations = 69
        case registerConnection = 70
        case selectMemoryLocation = 84
    }

    private struct Registration: Decodable { let sessionId: String }
    private struct Session: Decodable {
        struct File: Decodable { let path: String }
        let sessionPath: File
    }
    private struct Locations: Decodable {
        let memoryLocations: [SessionMarker]?
    }

    private let connectionID: String
    private let sessionPath: String
    private let proTools: ProToolsApp
    public nonisolated let markers: [SessionMarker]

    private init(connectionID: String, sessionPath: String, proTools: ProToolsApp, markers: [SessionMarker]) {
        self.connectionID = connectionID
        self.sessionPath = sessionPath
        self.proTools = proTools
        self.markers = markers
    }

    public static func open(in proTools: ProToolsApp) async throws -> MarkerSearch {
        try Task.checkCancellation()
        let registration: Registration = try request(.registerConnection, body: [
            "company_name": "Flo Tools", "application_name": "Flo Tools",
        ])
        let connectionID = registration.sessionId
        let path = try currentSession(in: connectionID)
        let markers = try readMarkers(in: connectionID)
        guard try currentSession(in: connectionID) == path else {
            throw FloError.couldNot("read markers because the Pro Tools session changed")
        }
        return MarkerSearch(connectionID: connectionID, sessionPath: path, proTools: proTools, markers: markers)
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

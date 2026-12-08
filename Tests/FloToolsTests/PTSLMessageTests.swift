import Foundation
import Testing
@testable import FloProTools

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

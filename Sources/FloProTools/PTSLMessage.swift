import FloSystem
import Foundation

/// The small protobuf envelope used by the Pro Tools scripting service. Command
/// bodies and results are JSON inside an uncompressed gRPC message.
enum PTSLMessage {
    static func integer(_ field: UInt64, _ value: UInt64) -> Data {
        varint(field << 3) + varint(value)
    }

    static func bytes(_ field: UInt64, _ value: Data) -> Data {
        varint(field << 3 | 2) + varint(UInt64(value.count)) + value
    }

    static func completedResponse(_ data: Data, command: UInt64) throws -> Data {
        var frames = Reader(data)
        while !frames.done {
            guard try frames.take(1).first == 0 else { throw invalidResponse }
            let length = try frames.take(4).reduce(0) { ($0 << 8) | Int($1) }
            let fields = try Fields(frames.take(length))
            guard let encodedHeader = fields.bytes[1] else { throw invalidResponse }
            let header = try Fields(encodedHeader)
            guard header.integers[2] == command else { throw invalidResponse }
            if header.integers[3] == 3 { return fields.bytes[2] ?? Data() }
        }
        throw FloError.couldNot("read Memory Locations using the Pro Tools scripting service")
    }

    private static var invalidResponse: FloError { .unexpectedValue("the Pro Tools scripting response") }

    private static func varint(_ value: UInt64) -> Data {
        var value = value
        var result = Data()
        while value >= 128 {
            result.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        result.append(UInt8(value))
        return result
    }

    private struct Reader {
        let data: Data
        var offset: Data.Index

        init(_ data: Data) {
            self.data = data
            offset = data.startIndex
        }

        var done: Bool { offset == data.endIndex }

        mutating func take(_ count: Int) throws -> Data {
            guard count <= data.endIndex - offset else { throw invalidResponse }
            let end = offset + count
            defer { offset = end }
            return data[offset..<end]
        }

        mutating func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard !done else { throw invalidResponse }
                let byte = data[offset]
                offset += 1
                guard shift < 63 || byte <= 1 else { throw invalidResponse }
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
            }
            throw invalidResponse
        }
    }

    private struct Fields {
        var integers: [UInt64: UInt64] = [:]
        var bytes: [UInt64: Data] = [:]

        init(_ data: Data) throws {
            var reader = Reader(data)
            while !reader.done {
                let tag = try reader.varint()
                let field = tag >> 3
                switch tag & 7 {
                case 0: integers[field] = try reader.varint()
                case 1: _ = try reader.take(8)
                case 2:
                    guard let length = Int(exactly: try reader.varint()) else { throw invalidResponse }
                    bytes[field] = try reader.take(length)
                case 5: _ = try reader.take(4)
                default: throw invalidResponse
                }
            }
        }
    }
}

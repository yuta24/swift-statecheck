#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The only JSON encoder/decoder configuration StateCheck uses. Output is byte-deterministic.
enum StateCheckJSON {
    /// Compact (one line), `.sortedKeys`, `.withoutEscapingSlashes`. No trailing newline.
    static func encode<T: Encodable>(_ value: T) throws -> [UInt8] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Array(try encoder.encode(value))
    }

    static func decode<T: Decodable>(_ type: T.Type, from bytes: [UInt8]) throws -> T {
        try JSONDecoder().decode(type, from: Data(bytes))
    }
}

extension TraceValue {
    /// Encodes `value` with `StateCheckJSON` and decodes the bytes as a `TraceValue`.
    init<T: Encodable>(encoding value: T) throws {
        self = try StateCheckJSON.decode(TraceValue.self, from: StateCheckJSON.encode(value))
    }

    /// Encodes `self` with `StateCheckJSON` and decodes the bytes as `T`.
    func decode<T: Decodable>(as type: T.Type) throws -> T {
        try StateCheckJSON.decode(type, from: StateCheckJSON.encode(self))
    }

    /// `true` if every `.double` inside (recursively) is finite.
    var isFinite: Bool {
        switch self {
        case .double(let d): d.isFinite
        case .array(let items): items.allSatisfy(\.isFinite)
        case .object(let entries): entries.values.allSatisfy(\.isFinite)
        case .null, .bool, .int, .uint, .string: true
        }
    }
}

private func encodeDocument<T: Encodable>(_ value: T) throws(TraceEncodingFailure) -> [UInt8] {
    do {
        return try StateCheckJSON.encode(value)
    } catch {
        throw TraceEncodingFailure(code: .nonFiniteNumber, stepIndex: nil)
    }
}

extension TraceDocument {
    /// One-line UTF-8 JSON with sorted keys. Fails with `.nonFiniteNumber` for a non-finite
    /// `.double`. With nesting beyond a few hundred levels it can also return `.nonFiniteNumber`
    /// or the process can stop during encoding (see the limits on `TraceValue`).
    public func jsonBytes() throws(TraceEncodingFailure) -> [UInt8] {
        try encodeDocument(self)
    }
}

extension ResultDocument {
    /// One-line UTF-8 JSON with sorted keys. Fails with `.nonFiniteNumber` for a non-finite
    /// `.double`. With nesting beyond a few hundred levels it can also return `.nonFiniteNumber`
    /// or the process can stop during encoding (see the limits on `TraceValue`).
    public func jsonBytes() throws(TraceEncodingFailure) -> [UInt8] {
        try encodeDocument(self)
    }
}

extension ChoiceSequence {
    /// One-line `statecheck.choices` v1 JSON with sorted keys. Never fails.
    public func jsonBytes() -> [UInt8] {
        do {
            return try StateCheckJSON.encode(self)
        } catch {
            preconditionFailure("ChoiceSequence always encodes")
        }
    }
}

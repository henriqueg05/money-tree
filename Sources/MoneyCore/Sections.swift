import BankShared
import Foundation

// A section can hold a secret, so none of these ever shows its contents when printed or dumped.
extension Sections: HiddenWhenPrinted {}
extension JSONValue: HiddenWhenPrinted {}
/// Without a mirror of its own, so that the checks can still go through its fields; its sections stay hidden.
extension VaultData: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "hidden" }
    public var debugDescription: String { "hidden" }
}

// Data a feature keeps under its own key, and whatever this version does not know.
// Both are written back as they were, so that an older or parallel version loses nothing.

/// Any JSON value, held without loss. Whole numbers stay whole: money never passes through Double.
public enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case unsigned(UInt64)
    case double(Double)
    /// A number with more digits than a Double holds.
    case decimal(Decimal)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        /// The decoder takes 9007199254740992.5 for a whole number, as the nearest Double is one.
        func isExactly(_ whole: Decimal) -> Bool { (try? c.decode(Decimal.self)).map { $0 == whole } ?? true }
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self), isExactly(Decimal(v)) { self = .int(v) }
        else if let v = try? c.decode(UInt64.self), isExactly(Decimal(v)) { self = .unsigned(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else {
            let near = try? c.decode(Double.self), exact = try? c.decode(Decimal.self)
            if let near, exact == nil || Decimal(string: "\(near)") == exact { self = .double(near) }
            else if let exact { self = .decimal(exact) }
            else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a JSON value.") }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .unsigned(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .decimal(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

/// What each feature keeps, under its own key.
///
/// A section is read with the type that wrote it. A later version of that type must still read
/// the earlier shape: make added fields optional.
public struct Sections: Codable, Equatable, Sendable {
    private var values: [String: JSONValue] = [:]

    public init() {}
    public init(from decoder: Decoder) throws { values = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(values)
    }

    public var keys: [String] { values.keys.sorted() }
    public var isEmpty: Bool { values.isEmpty }
    public func contains(_ key: String) -> Bool { values[key] != nil }
    /// The section as stored.
    public func raw(for key: String) -> JSONValue? { values[key] }

    /// Nil when there is no such section. Throws when there is one that is not a `T`.
    public func value<T: Decodable>(_ type: T.Type, for key: String) throws -> T? {
        try values[key].map { try JSONDecoder().decode(T.self, from: JSONEncoder().encode($0)) }
    }

    /// Writes a section. Fields of the stored one that `T` does not know are kept. Throws, and
    /// changes nothing, when the stored section is not a `T`: `remove` it first if it must go.
    public mutating func set<T: Codable>(_ value: T, for key: String) throws {
        let new = try Self.tree(value)
        guard let stored = values[key], let old = try self.value(T.self, for: key) else {
            values[key] = new
            return
        }
        values[key] = Self.carry(stored, known: try Self.tree(old), into: new)
    }

    public mutating func remove(_ key: String) { values[key] = nil }

    /// Makes this section the same as in `other`, or removes it when `other` has none.
    public mutating func take(_ key: String, from other: Sections) { values[key] = other.values[key] }

    private static func tree<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    /// `new`, with what `stored` holds beyond `known`: `known` is what `T` makes of `stored`,
    /// so a key missing from it is one `T` does not know, and a key only missing from `new` was removed.
    private static func carry(_ stored: JSONValue, known: JSONValue, into new: JSONValue) -> JSONValue {
        switch (stored, known, new) {
        case (.object(let s), .object(let k), .object(var n)):
            for (key, was) in s {
                if let seen = k[key] {
                    if let now = n[key] { n[key] = carry(was, known: seen, into: now) }
                } else if n[key] == nil {
                    n[key] = was
                }
            }
            return .object(n)
        case (.array(let s), .array(let k), .array(let n)):
            return .array(carry(s, known: k, into: n))
        default:
            return new
        }
    }

    /// Items with an "id" are matched by it, and those of a dictionary by their key.
    /// Others only when unchanged, as nothing else says which is which.
    private static func carry(_ stored: [JSONValue], known: [JSONValue], into new: [JSONValue]) -> [JSONValue] {
        func id(_ v: JSONValue) -> JSONValue? {
            guard case .object(let o) = v else { return nil }
            return o["id"]
        }
        if let s = pairs(stored), let k = pairs(known), pairs(new) != nil {
            return new.indices.map { i in
                guard i % 2 == 1, let was = s[new[i - 1]], let seen = k[new[i - 1]] else { return new[i] }
                return carry(was, known: seen, into: new[i])
            }
        }
        var free = Array(stored.indices), seen = Array(known.indices)
        return new.map { item in
            let k: Int?, s: Int?
            if let wanted = id(item) {
                k = seen.first { id(known[$0]) == wanted }
                s = free.first { id(stored[$0]) == wanted }
            } else {
                k = seen.first { known[$0] == item }
                s = k.flatMap { k in free.first { covers(stored[$0], known[k]) } }
            }
            guard let k, let s else { return item }
            free.removeAll { $0 == s }
            seen.removeAll { $0 == k }
            return carry(stored[s], known: known[k], into: item)
        }
    }

    /// A dictionary whose keys are not text, such as `[UUID: T]`, is written as key, value, key, value, in any order.
    private static func pairs(_ list: [JSONValue]) -> [JSONValue: JSONValue]? {
        guard list.count % 2 == 0 else { return nil }
        var out: [JSONValue: JSONValue] = [:]
        for i in stride(from: 0, to: list.count, by: 2) {
            switch list[i] {
            case .string, .int, .unsigned: if out.updateValue(list[i + 1], forKey: list[i]) != nil { return nil }
            default: return nil
            }
        }
        return out
    }

    /// Whether `known` could have been read from `stored`.
    private static func covers(_ stored: JSONValue, _ known: JSONValue) -> Bool {
        switch (stored, known) {
        case (.object(let s), .object(let k)): k.allSatisfy { key, v in s[key].map { covers($0, v) } ?? false }
        case (.array(let s), .array(let k)): s.count == k.count && zip(s, k).allSatisfy { covers($0, $1) }
        default: stored == known
        }
    }
}

/// A key of any name, for the ones this version does not know.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

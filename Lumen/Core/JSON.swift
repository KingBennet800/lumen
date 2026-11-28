import Foundation

/// A loosely typed JSON value, for walking YouTube's deeply nested responses.
/// Missing keys and indexes read as `.null`, so long paths never crash.
enum JSON: Sendable {
    case dictionary([String: JSON])
    case list([JSON])
    case characters(String)
    case number(Double)
    case boolean(Bool)
    case null

    init(data: Data) throws {
        let raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        self = JSON(any: raw)
    }

    init(any value: Any) {
        switch value {
        case let dict as [String: Any]:
            self = .dictionary(dict.mapValues { JSON(any: $0) })
        case let list as [Any]:
            self = .list(list.map { JSON(any: $0) })
        case let text as String:
            self = .characters(text)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .boolean(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        default:
            self = .null
        }
    }

    subscript(key: String) -> JSON {
        if case .dictionary(let dict) = self { return dict[key] ?? .null }
        return .null
    }

    subscript(index: Int) -> JSON {
        if case .list(let list) = self, list.indices.contains(index) { return list[index] }
        return .null
    }

    var exists: Bool {
        if case .null = self { return false }
        return true
    }

    var string: String? {
        switch self {
        case .characters(let s): return s
        case .number(let n): return n.rounded() == n ? String(Int64(n)) : String(n)
        case .boolean(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var int: Int? {
        switch self {
        case .number(let n): return Int(n)
        case .characters(let s): return Int(s)
        default: return nil
        }
    }

    var double: Double? {
        switch self {
        case .number(let n): return n
        case .characters(let s): return Double(s)
        default: return nil
        }
    }

    var bool: Bool? {
        switch self {
        case .boolean(let b): return b
        case .characters(let s): return s == "true"
        default: return nil
        }
    }

    var array: [JSON] {
        if case .list(let list) = self { return list }
        return []
    }

    var object: [String: JSON]? {
        if case .dictionary(let dict) = self { return dict }
        return nil
    }

    /// Text from YouTube's text containers: `simpleText`, `runs` or `content`.
    var text: String? {
        if let s = self["simpleText"].string { return s }
        if case .list(let runs) = self["runs"] {
            let joined = runs.compactMap { $0["text"].string }.joined()
            return joined.isEmpty ? nil : joined
        }
        if let s = self["content"].string { return s }
        if case .characters(let s) = self { return s }
        return nil
    }

    /// Depth-first search for the first value stored under `key`.
    func first(_ key: String) -> JSON? {
        switch self {
        case .dictionary(let dict):
            if let hit = dict[key] { return hit }
            for value in dict.values {
                if let hit = value.first(key) { return hit }
            }
        case .list(let list):
            for value in list {
                if let hit = value.first(key) { return hit }
            }
        default:
            break
        }
        return nil
    }

    /// Every value stored under `key`, anywhere in the tree.
    func all(_ key: String) -> [JSON] {
        var found: [JSON] = []
        collect(key, into: &found)
        return found
    }

    private func collect(_ key: String, into found: inout [JSON]) {
        switch self {
        case .dictionary(let dict):
            for (k, value) in dict {
                if k == key { found.append(value) }
                value.collect(key, into: &found)
            }
        case .list(let list):
            for value in list { value.collect(key, into: &found) }
        default:
            break
        }
    }

    /// The largest image in a `thumbnails` or `sources` list.
    var bestImageURL: URL? {
        let list = self["thumbnails"].exists ? self["thumbnails"].array
            : self["sources"].exists ? self["sources"].array
            : self.array
        let best = list.max { ($0["width"].int ?? 0) < ($1["width"].int ?? 0) }
        guard var raw = best?["url"].string else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        return URL(string: raw)
    }
}

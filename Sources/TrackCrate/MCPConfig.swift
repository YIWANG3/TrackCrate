import Foundation

/// Edit just the server entry. Re-encoding a whole client settings file would
/// discard JSONC comments and could change unrelated values or formatting.
struct MCPConfig {
    static let invalid = Failure(L("无法安全修改配置，请检查文件格式或手动配置。"))
    static let conflict = Failure(L("已有其他同名配置，已保留原文件。"))
    private let source: [UInt8]
    private let root: Object
    private let section: String
    private let servers: Object
    private let entry: Object
    private let name = "trackcrate"

    init(data: Data, section: String, entry: Object) throws {
        self.section = section
        self.entry = entry
        source = data.allSatisfy { [9,10,13,32].contains($0) } ? Array("{}\n".utf8) : Array(data)
        guard let object = try JSONSerialization.jsonObject(with: Data(source), options: .json5Allowed) as? Object,
              object[section] == nil || object[section] is Object else { throw Self.invalid }
        root = object
        servers = object[section] as? Object ?? [:]
    }

    func installed() throws -> Bool {
        guard let existing = servers[name] else { return false }
        guard NSDictionary(dictionary: entry).isEqual(existing) else { throw Self.conflict }
        return true
    }

    /// Get the immediate children of one object, skipping nested values and
    /// quoted delimiters. Only double-quoted keys in the edited objects qualify.
    private struct Field {
        let key: Range<Int>
        let value: Range<Int>
        let comma: Int?
    }
    private func fields(start: Int) throws -> (Int,[String:Field]) {
        var i = start
        let end = source.count
        func skip() throws {
            while i < end {
                if [9,10,13,32].contains(source[i]) { i += 1; continue }
                guard source[i] == 47, i+1 < end else { break }
                if source[i+1] == 47 {
                    i += 2
                    while i < end && source[i] != 10 && source[i] != 13 { i += 1 }
                } else if source[i+1] == 42 {
                    i += 2
                    while i+1 < end && !(source[i] == 42 && source[i+1] == 47) { i += 1 }
                    i += 2
                } else { throw Self.invalid }
            }
        }
        func quoted() throws {
            guard i < end, source[i] == 34 else { throw Self.invalid }
            i += 1
            while i < end {
                if source[i] == 34 { i += 1; return }
                i += source[i] == 92 ? 2 : 1
            }
            throw Self.invalid
        }
        try skip()
        guard i < end, source[i] == 123 else { throw Self.invalid }
        i += 1
        let insertion = i
        var result = [String:Field]()
        while i < end {
            try skip()
            if i < end && source[i] == 125 { return (insertion,result) }
            let keyStart = i
            try quoted()
            let range = keyStart..<i
            let key = try JSONDecoder().decode(String.self, from: Data(source[range]))
            try skip()
            guard result[key] == nil, i < end, source[i] == 58 else { throw Self.invalid }
            i += 1
            try skip()
            let valueStart = i
            var depth = 0, valueEnd = i
            while i < end {
                try skip()
                guard i < end else { throw Self.invalid }
                let byte = source[i]
                if depth == 0 && (byte == 44 || byte == 125) { break }
                if byte == 34 { try quoted() }
                else {
                    if byte == 39 { throw Self.invalid }
                    if byte == 123 || byte == 91 { depth += 1 }
                    if byte == 125 || byte == 93 { depth -= 1 }
                    i += 1
                }
                valueEnd = i
            }
            guard valueEnd > valueStart, i < end else { throw Self.invalid }
            let comma = source[i] == 44 ? i : nil
            result[key] = Field(key:range, value:valueStart..<valueEnd, comma:comma)
            if comma != nil { i += 1 }
        }
        throw Self.invalid
    }

    func changed(install: Bool) throws -> Data {
        guard try installed() != install else { return Data(source) }
        let (top, keys) = try fields(start: 0)
        let group = try keys[section].map { try fields(start: $0.value.lowerBound) }
        guard Set(keys.keys) == Set(root.keys), Set((group?.1 ?? [:]).keys) == Set(servers.keys) else { throw Self.invalid }
        var bytes = source
        var expected = root, changed = servers
        if install {
            let payload = group == nil ? [name:entry] as Object : entry
            let encoded = try JSONSerialization.data(withJSONObject:payload, options:[.sortedKeys,.withoutEscapingSlashes])
            let key = group == nil ? section : name
            let indent = group == nil ? "  " : "    "
            let comma = (group?.1.isEmpty ?? keys.isEmpty) ? "" : ","
            let insertion = "\n" + indent + "\"\(key)\": " + String(decoding:encoded, as:UTF8.self) + comma + "\n"
            bytes.insert(contentsOf:insertion.utf8, at:group?.0 ?? top)
            changed[name] = entry
        } else {
            guard let fields = group?.1, let item = fields[name] else { throw Self.invalid }
            // Delete the comma separately to leave even inline comments intact.
            let comma = item.comma ?? fields.values.compactMap(\.comma).filter { $0 < item.key.lowerBound }.max()
            if let comma, comma >= item.value.upperBound { bytes.remove(at:comma) }
            bytes.removeSubrange(item.key.lowerBound..<item.value.upperBound)
            if let comma, comma < item.key.lowerBound { bytes.remove(at:comma) }
            changed[name] = nil
        }
        expected[section] = changed
        let output = Data(bytes)
        let check = try JSONSerialization.jsonObject(with:output, options:.json5Allowed)
        guard NSDictionary(dictionary:expected).isEqual(check) else { throw Self.invalid }
        return output
    }
}

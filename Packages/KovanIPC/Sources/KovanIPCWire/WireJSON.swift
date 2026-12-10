/// Minimal JSON helpers on raw bytes: string escaping and a scanner that locates a top-level
/// member without building a tree, so a payload can be forwarded and extracted untouched.
public enum WireJSON {
    private static let maxDepth = 512

    /// Whether `byte` is JSON insignificant whitespace.
    public static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
    }

    /// Appends `text` as a quoted JSON string. Invalid UTF-8 is repaired with U+FFFD.
    ///
    /// When `maxBytes` is given, the escaped content stops before exceeding it (at a character boundary).
    public static func appendString(_ text: [UInt8], to out: inout [UInt8], maxBytes: Int? = nil) {
        out.append(UInt8(ascii: "\""))
        let hex = Array("0123456789abcdef".utf8)
        var written = 0
        // Repairing decode on purpose: the hook must send *something* even for stdin that is not UTF-8.
        // swiftlint:disable:next optional_data_string_conversion
        let repaired = String(decoding: text, as: UTF8.self)
        for scalar in repaired.unicodeScalars {
            let piece: [UInt8]
            switch scalar.value {
            case 0x22: piece = [0x5C, 0x22]
            case 0x5C: piece = [0x5C, 0x5C]
            case 0x0A: piece = [0x5C, UInt8(ascii: "n")]
            case 0x0D: piece = [0x5C, UInt8(ascii: "r")]
            case 0x09: piece = [0x5C, UInt8(ascii: "t")]
            case 0x08: piece = [0x5C, UInt8(ascii: "b")]
            case 0x0C: piece = [0x5C, UInt8(ascii: "f")]
            case 0..<0x20:
                piece = [0x5C, UInt8(ascii: "u"), 0x30, 0x30, hex[Int(scalar.value >> 4)], hex[Int(scalar.value & 15)]]
            default: piece = Array(scalar.utf8)
            }
            if let maxBytes, written + piece.count > maxBytes { break }
            out.append(contentsOf: piece)
            written += piece.count
        }
        out.append(UInt8(ascii: "\""))
    }

    /// Finds the value of the first top-level member named `key` in a JSON object.
    ///
    /// Returns the byte range of the value (no surrounding whitespace), or `nil` when the input is
    /// not an object, the key is absent or the structure is not scannable. Values are skipped, not
    /// validated; validate the whole document with a real parser when that matters.
    public static func valueRange(forTopLevelKey key: String, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        let wanted = Array(key.utf8)
        var index = 0
        skipWhitespace(bytes, &index)
        guard index < bytes.count, bytes[index] == UInt8(ascii: "{") else { return nil }
        index += 1
        while true {
            skipWhitespace(bytes, &index)
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\""),
                let keyEnd = skipString(bytes, from: index)
            else { return nil }
            let matches = bytes[(index + 1)..<(keyEnd - 1)].elementsEqual(wanted)
            index = keyEnd
            skipWhitespace(bytes, &index)
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
            index += 1
            skipWhitespace(bytes, &index)
            let start = index
            guard let end = skipValue(bytes, from: index) else { return nil }
            if matches { return start..<end }
            index = end
            skipWhitespace(bytes, &index)
            guard index < bytes.count, bytes[index] == UInt8(ascii: ",") else { return nil }
            index += 1
        }
    }

    /// Decodes the JSON string literal at `range` into UTF-8 bytes; `nil` when it is not a string.
    public static func decodeString(in bytes: UnsafeBufferPointer<UInt8>, range: Range<Int>) -> [UInt8]? {
        guard range.count >= 2, bytes[range.lowerBound] == UInt8(ascii: "\""),
            bytes[range.upperBound - 1] == UInt8(ascii: "\"")
        else { return nil }
        var out: [UInt8] = []
        var index = range.lowerBound + 1
        let end = range.upperBound - 1
        while index < end {
            let byte = bytes[index]
            guard byte == 0x5C else {
                out.append(byte)
                index += 1
                continue
            }
            guard index + 1 < end else { return nil }
            index += 1
            switch bytes[index] {
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "u"):
                guard let scalar = decodeUnicodeEscape(bytes, &index, end: end) else { return nil }
                out.append(contentsOf: scalar.utf8)
                continue
            default: out.append(bytes[index])  // quote, backslash, slash
            }
            index += 1
        }
        return out
    }

    /// `index` is on the `u`; four hex digits follow. Leaves `index` after the escape (pair).
    private static func decodeUnicodeEscape(
        _ bytes: UnsafeBufferPointer<UInt8>,
        _ index: inout Int,
        end: Int
    ) -> Unicode.Scalar? {
        guard var code = hex4(bytes, index + 1, end: end) else { return nil }
        index += 5
        if (0xD800..<0xDC00).contains(code) {
            guard index + 1 < end, bytes[index] == 0x5C, bytes[index + 1] == UInt8(ascii: "u"),
                let low = hex4(bytes, index + 2, end: end), (0xDC00..<0xE000).contains(low)
            else { return Unicode.Scalar(0xFFFD) }
            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
            index += 6
        }
        return Unicode.Scalar(code) ?? Unicode.Scalar(0xFFFD)
    }

    private static func hex4(_ bytes: UnsafeBufferPointer<UInt8>, _ at: Int, end: Int) -> UInt32? {
        guard at + 4 <= end else { return nil }
        var value: UInt32 = 0
        for offset in 0..<4 {
            guard let digit = hexValue(bytes[at + offset]) else { return nil }
            value = value << 4 | digit
        }
        return value
    }

    private static func hexValue(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 0x30...0x39: return UInt32(byte - 0x30)
        case 0x61...0x66: return UInt32(byte - 0x61 + 10)
        case 0x41...0x46: return UInt32(byte - 0x41 + 10)
        default: return nil
        }
    }

    private static func skipWhitespace(_ bytes: UnsafeBufferPointer<UInt8>, _ index: inout Int) {
        while index < bytes.count, isWhitespace(bytes[index]) { index += 1 }
    }

    /// `start` is on the opening quote; returns the index after the closing quote.
    private static func skipString(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var index = start + 1
        while index < bytes.count {
            switch bytes[index] {
            case 0x5C: index += 2
            case UInt8(ascii: "\""): return index + 1
            default: index += 1
            }
        }
        return nil
    }

    private static func skipValue(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        switch bytes[start] {
        case UInt8(ascii: "\""):
            return skipString(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            return skipContainer(bytes, from: start)
        default:
            var index = start
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: ",") || byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]")
                    || isWhitespace(byte)
                {
                    break
                }
                index += 1
            }
            return index > start ? index : nil
        }
    }

    private static func skipContainer(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        var depth = 0
        var index = start
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\""):
                guard let next = skipString(bytes, from: index) else { return nil }
                index = next
                continue
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                if depth > maxDepth { return nil }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
                if depth == 0 { return index + 1 }
            default: break
            }
            index += 1
        }
        return nil
    }
}

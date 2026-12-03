//
//  VDFParser.swift
//  GmacKit
//
//  This file is part of Gmac, a fork of Whisky.
//
//  Gmac is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Gmac is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Gmac.
//  If not, see https://www.gnu.org/licenses/.
//

import Foundation

/// A value in a parsed Valve Data Format (VDF) document: either a string or a
/// nested key-value object.
public enum VDFValue: Equatable, Sendable {
    case string(String)
    indirect case object([String: VDFValue])

    /// The string content, or `nil` for objects.
    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    /// The nested object, or `nil` for strings.
    public var objectValue: [String: VDFValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    /// The string content converted to `Int`, or `nil`.
    public var intValue: Int? {
        stringValue.flatMap(Int.init)
    }
}

/// Errors thrown by ``VDFParser``.
public enum VDFParseError: LocalizedError, Equatable {
    /// A token appeared where the grammar doesn't allow it.
    case unexpectedToken(line: Int)
    /// A quoted string reached the end of its line or the document unclosed.
    case unterminatedString(line: Int)
    /// The document ended inside an unclosed object.
    case unexpectedEnd

    public var errorDescription: String? {
        switch self {
        case let .unexpectedToken(line):
            "Unexpected token at line \(line)"
        case let .unterminatedString(line):
            "Unterminated string at line \(line)"
        case .unexpectedEnd:
            "Unexpected end of document inside an unclosed object"
        }
    }
}

/// Parses the text flavor of Valve's KeyValues format ("VDF"), the format of
/// Steam's `appmanifest_*.acf`, `libraryfolders.vdf`, and `config.vdf`.
///
/// Supported grammar: quoted keys, quoted string values, `{}` nesting,
/// `\\` and `\"` escapes, and `//` line comments. Keys are lowercased on
/// parse because Valve's own files are case-inconsistent (`"AppState"`,
/// `"appid"`, `"StateFlags"`). Duplicate keys keep the last occurrence.
/// Binary VDF is not supported.
public enum VDFParser {
    /// Parses a VDF document into its top-level key-value pairs.
    ///
    /// - Parameter text: The document text.
    /// - Returns: The top-level object, typically a single key like
    ///   `"appstate"` or `"libraryfolders"` mapping to a nested object.
    /// - Throws: ``VDFParseError`` if the document is malformed.
    public static func parse(_ text: String) throws -> [String: VDFValue] {
        if let result = try text.utf8.withContiguousStorageIfAvailable({ buffer -> [String: VDFValue] in
            var scanner = Scanner(bytes: buffer)
            return try parseObjectBody(&scanner, isTopLevel: true)
        }) {
            return result
        }
        let copied = Array(text.utf8)
        return try copied.withUnsafeBufferPointer { buffer in
            var scanner = Scanner(bytes: buffer)
            return try parseObjectBody(&scanner, isTopLevel: true)
        }
    }

    // MARK: - Tokenizer

    private enum Token: Equatable {
        case string(String)
        case openBrace
        case closeBrace
    }

    /// A scanner over the document's UTF-8 bytes.
    private struct Scanner {
        let bytes: UnsafeBufferPointer<UInt8>
        var index = 0
        var line = 1

        init(bytes: UnsafeBufferPointer<UInt8>) {
            self.bytes = bytes
            if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
                self.index = 3
            }
        }

        private static let lineFeed: UInt8 = 0x0A
        private static let carriageReturn: UInt8 = 0x0D
        private static let space: UInt8 = 0x20
        private static let tab: UInt8 = 0x09
        private static let verticalTab: UInt8 = 0x0B
        private static let formFeed: UInt8 = 0x0C
        private static let quote: UInt8 = 0x22
        private static let backslash: UInt8 = 0x5C
        private static let slash: UInt8 = 0x2F
        private static let openBraceByte: UInt8 = 0x7B
        private static let closeBraceByte: UInt8 = 0x7D

        mutating func skipWhitespaceAndComments() {
            let count = bytes.count
            while index < count {
                let byte = bytes[index]
                if byte == Self.lineFeed {
                    line += 1
                    index += 1
                } else if byte == Self.carriageReturn
                    || byte == Self.space
                    || byte == Self.tab
                    || byte == Self.verticalTab
                    || byte == Self.formFeed {
                    index += 1
                } else if byte == Self.slash,
                          index + 1 < count,
                          bytes[index + 1] == Self.slash {
                    index += 2
                    while index < count,
                          bytes[index] != Self.lineFeed,
                          bytes[index] != Self.carriageReturn {
                        index += 1
                    }
                } else {
                    break
                }
            }
        }

        /// Returns the next token, or `nil` at end of document.
        mutating func nextToken() throws -> Token? {
            skipWhitespaceAndComments()
            guard index < bytes.count else { return nil }

            switch bytes[index] {
            case Self.openBraceByte:
                index += 1
                return .openBrace
            case Self.closeBraceByte:
                index += 1
                return .closeBrace
            case Self.quote:
                return try .string(scanQuotedString())
            default:
                throw VDFParseError.unexpectedToken(line: line)
            }
        }

        private mutating func scanQuotedString() throws -> String {
            let startLine = line
            index += 1 // consume the opening quote
            let segmentStart = index
            let count = bytes.count
            var escaped: [UInt8]?

            while index < count {
                let byte = bytes[index]
                if byte == Self.quote {
                    let result: String
                    if let buffer = escaped {
                        // Lossy decoding keeps a malformed manifest readable rather than
                        // failing the whole library scan.
                        // swiftlint:disable:next optional_data_string_conversion
                        result = String(decoding: buffer, as: UTF8.self)
                    } else {
                        // swiftlint:disable:next optional_data_string_conversion
                        result = String(decoding: bytes[segmentStart ..< index], as: UTF8.self)
                    }
                    index += 1
                    return result
                } else if byte == Self.backslash {
                    // Escape: append the next byte literally. This maps
                    // \\ to \ and \" to " — the two escapes Valve emits.
                    guard index + 1 < count else {
                        throw VDFParseError.unterminatedString(line: startLine)
                    }
                    if escaped == nil {
                        escaped = Array(bytes[segmentStart ..< index])
                    }
                    escaped?.append(bytes[index + 1])
                    index += 2
                } else if byte == Self.lineFeed || byte == Self.carriageReturn {
                    throw VDFParseError.unterminatedString(line: startLine)
                } else {
                    escaped?.append(byte)
                    index += 1
                }
            }
            throw VDFParseError.unterminatedString(line: startLine)
        }
    }

    private static func lowercaseKey(_ key: String) -> String {
        var hasUppercaseASCII = false
        for byte in key.utf8 {
            if byte >= 0x80 {
                return key.lowercased()
            }
            if byte >= 0x41, byte <= 0x5A {
                hasUppercaseASCII = true
            }
        }
        guard hasUppercaseASCII else {
            return key
        }
        let lowered = key.utf8.map { byte in
            (byte >= 0x41 && byte <= 0x5A) ? (byte + 0x20) : byte
        }
        return String(bytes: lowered, encoding: .utf8) ?? key.lowercased()
    }

    // MARK: - Parser

    private static let maxNestingDepth = 128

    private static func parseObjectBody(
        _ scanner: inout Scanner,
        isTopLevel: Bool,
        depth: Int = 0
    ) throws -> [String: VDFValue] {
        guard depth <= maxNestingDepth else {
            throw VDFParseError.unexpectedToken(line: scanner.line)
        }
        var result: [String: VDFValue] = [:]

        while true {
            guard let token = try scanner.nextToken() else {
                if isTopLevel { return result }
                throw VDFParseError.unexpectedEnd
            }

            switch token {
            case .closeBrace:
                if isTopLevel {
                    throw VDFParseError.unexpectedToken(line: scanner.line)
                }
                return result

            case let .string(key):
                result[lowercaseKey(key)] = try parseValue(&scanner, depth: depth)

            case .openBrace:
                throw VDFParseError.unexpectedToken(line: scanner.line)
            }
        }
    }

    private static func parseValue(_ scanner: inout Scanner, depth: Int) throws -> VDFValue {
        guard let token = try scanner.nextToken() else {
            throw VDFParseError.unexpectedEnd
        }
        switch token {
        case let .string(value):
            return .string(value)
        case .openBrace:
            return try .object(parseObjectBody(&scanner, isTopLevel: false, depth: depth + 1))
        case .closeBrace:
            throw VDFParseError.unexpectedToken(line: scanner.line)
        }
    }
}

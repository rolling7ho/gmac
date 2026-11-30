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
        var scanner = Scanner(text: text)
        return try parseObjectBody(&scanner, isTopLevel: true)
    }

    // MARK: - Tokenizer

    private enum Token: Equatable {
        case string(String)
        case openBrace
        case closeBrace
    }

    /// A scanner over the document's UTF-8 bytes.
    ///
    /// Byte scanning matters: `Array(text)` segments the whole document into
    /// grapheme clusters, which costs far more than reading bytes and allocates
    /// a wide element per scalar. Steam keeps VDF documents in `config.vdf` and
    /// one `appmanifest_*.acf` per installed game, and every library scan parses
    /// all of them, so that constant factor dominated enumeration.
    ///
    /// The grammar is ASCII: braces, quotes, whitespace, and the `\\` and `\"`
    /// escapes. Quoted values may contain any UTF-8, which is collected as bytes
    /// and decoded once, so non-ASCII game names survive unchanged.
    private struct Scanner {
        let bytes: [UInt8]
        var index = 0
        var line = 1

        init(text: String) {
            self.bytes = Array(text.utf8)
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
            var value: [UInt8] = []
            let count = bytes.count

            while index < count {
                let byte = bytes[index]
                if byte == Self.quote {
                    index += 1
                    // Lossy decoding keeps a malformed manifest readable rather than
                    // failing the whole library scan.
                    // swiftlint:disable:next optional_data_string_conversion
                    return String(decoding: value, as: UTF8.self)
                } else if byte == Self.backslash {
                    // Escape: append the next byte literally. This maps
                    // \\ to \ and \" to " — the two escapes Valve emits.
                    guard index + 1 < count else {
                        throw VDFParseError.unterminatedString(line: startLine)
                    }
                    value.append(bytes[index + 1])
                    index += 2
                } else if byte == Self.lineFeed || byte == Self.carriageReturn {
                    throw VDFParseError.unterminatedString(line: startLine)
                } else {
                    value.append(byte)
                    index += 1
                }
            }
            throw VDFParseError.unterminatedString(line: startLine)
        }
    }

    // MARK: - Parser

    private static func parseObjectBody(
        _ scanner: inout Scanner,
        isTopLevel: Bool
    ) throws -> [String: VDFValue] {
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
                result[key.lowercased()] = try parseValue(&scanner)

            case .openBrace:
                throw VDFParseError.unexpectedToken(line: scanner.line)
            }
        }
    }

    private static func parseValue(_ scanner: inout Scanner) throws -> VDFValue {
        guard let token = try scanner.nextToken() else {
            throw VDFParseError.unexpectedEnd
        }
        switch token {
        case let .string(value):
            return .string(value)
        case .openBrace:
            return try .object(parseObjectBody(&scanner, isTopLevel: false))
        case .closeBrace:
            throw VDFParseError.unexpectedToken(line: scanner.line)
        }
    }
}

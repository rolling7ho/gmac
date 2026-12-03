//
//  BugPropertyParsingTests.swift
//  GmacKitTests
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
@testable import GmacKit
import Testing

@Suite("Bug Regression Properties: Parsing and Formats")
struct BugPropertyParsingTests {
    @Test("VDFParser parses CRLF and LF documents identically with lowercased keys")
    func vdfParserCRLFEquivalence() {
        checkProperty(
            PropertyConfig("VDFParser CRLF equivalence", seed: 0x5644_4601),
            generate: { generateVDFCase(&$0) },
            shrink: { shrinkVDFCase($0) },
            verify: { sample in
                let lfDoc = serializeVDF(sample, mixedCRLF: false)
                let crlfDoc = serializeVDF(sample, mixedCRLF: true)
                let parsedLF = try VDFParser.parse(lfDoc)
                let parsedCRLF = try VDFParser.parse(crlfDoc)
                try requireProperty(parsedLF == parsedCRLF, "LF and CRLF parses diverged")
                try requireProperty(parsedLF == sample.expected, "Parsed tree mismatched expected reference")
            }
        )
    }

    @Test("VDFParser reports accurate line numbers across mixed CRLF and LF lines")
    func vdfParserCRLFErrorLineNumbers() {
        checkProperty(
            PropertyConfig("VDFParser CRLF error line numbers", seed: 0x5644_4602),
            generate: { generateVDFErrorCase(&$0) },
            verify: { sample in
                var caught: VDFParseError?
                do {
                    _ = try VDFParser.parse(sample.document)
                } catch let error as VDFParseError {
                    caught = error
                }
                let expected: VDFParseError = sample.unterminated
                    ? .unterminatedString(line: sample.expectedLine)
                    : .unexpectedToken(line: sample.expectedLine)
                try requireProperty(caught == expected, "Expected \(expected), got \(String(describing: caught))")
            }
        )
    }

    @Test("parseTasklistOutput recovers quoted commas and escaped quotes")
    func tasklistCSVQuotedFields() {
        checkProperty(
            PropertyConfig("Tasklist CSV parsing", seed: 0x4353_5603),
            generate: { generateTasklistCase(&$0) },
            shrink: { PropGen.shrinkArray($0) },
            verify: { rows in
                let csv = renderTasklistCSV(rows)
                let parsed = Wine.parseTasklistOutput(csv)
                try requireProperty(parsed.count == rows.count, "Count mismatch: \(parsed.count) vs \(rows.count)")
                for (actual, expected) in zip(parsed, rows) {
                    try requireProperty(actual.imageName == expected.name, "Image name mismatch")
                    try requireProperty(actual.winePID == expected.pid, "PID mismatch")
                    try requireProperty(actual.memoryUsage == expected.mem, "Memory mismatch")
                }
            }
        )
    }

    @Test("LinkInfo decodes UTF-16LE Unicode paths with two-byte null terminators")
    @MainActor
    func shellLinkUnicodePaths() async {
        await checkPropertyAsync(
            PropertyConfig("ShellLink UTF-16LE paths", seed: 0x4C4E_4B04, iterations: 40),
            generate: { generateShellLinkPath(&$0) },
            verify: { sample in
                try verifyShellLink(sample)
            }
        )
    }

    @Test("GraphicsAPIDetector rejects malformed PE magic and high RVAs without trapping")
    func graphicsAPIDetectorMalformedPESafety() {
        checkProperty(
            PropertyConfig("GraphicsAPIDetector PE safety", seed: 0x5045_0005, iterations: 60),
            generate: { generateMalformedPE(&$0) },
            verify: { peBytes in
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "prop-pe-\(UUID().uuidString).exe")
                try peBytes.write(to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                let detected = GraphicsAPIDetector.detect(executables: [url])
                try requireProperty(
                    detected == nil,
                    "Malformed PE unexpectedly detected \(String(describing: detected))"
                )
            }
        )
    }

    @Test("BitmapInfoHeader rejects Int32.min and invalid dimensions without trapping")
    func bitmapHeaderDimensionSafety() {
        checkProperty(
            PropertyConfig("BitmapInfoHeader dimension safety", seed: 0x424D_5006, iterations: 60),
            generate: { generateInvalidBitmapParams(&$0) },
            verify: { params in
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "prop-bmp-\(UUID().uuidString).bin")
                try createBitmapInfoHeaderData(params).write(to: url)
                defer { try? FileManager.default.removeItem(at: url) }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let info = BitmapInfoHeader(handle: handle, offset: 0)
                let rendered = info.renderBitmap(handle: handle, offset: 40)
                try requireProperty(rendered == nil, "Invalid bitmap header unexpectedly rendered")
            }
        )
    }

    @Test("GameConfigVariantSettings decodes enhancedSync 'none' without dropping it")
    func gameConfigEnhancedSyncDecoding() {
        checkProperty(
            PropertyConfig("GameConfigVariantSettings enhancedSync", seed: 0x4744_4207),
            generate: { generateSyncJSONCase(&$0) },
            verify: { sample in
                let data = Data(sample.json.utf8)
                let decoded = try JSONDecoder().decode(GameConfigVariantSettings.self, from: data)
                try requireProperty(
                    decoded.enhancedSync == sample.expected,
                    "Expected \(String(describing: sample.expected)), got \(String(describing: decoded.enhancedSync))"
                )
            }
        )
    }
}

private struct VDFEntry {
    let key: String
    let value: String
    let comment: String?
    let useCRLF: Bool
}

private struct VDFSample {
    let rootKey: String
    let entries: [VDFEntry]
    let expected: [String: VDFValue]
}

private func generateVDFCase(_ rng: inout SeededRNG) -> VDFSample {
    let rootKey = PropGen.randomCase("AppState", using: &rng)
    let count = PropGen.int(in: 1 ... 8, using: &rng)
    var entries: [VDFEntry] = []
    var expectedNested: [String: VDFValue] = [:]
    for idx in 0 ..< count {
        let baseKey = "Key_\(idx)_" + PropGen.asciiString(lengthRange: 2 ... 6, using: &rng)
        let key = PropGen.randomCase(baseKey, using: &rng)
        let rawValue = PropGen.asciiString(lengthRange: 0 ... 8, using: &rng)
            + (PropGen.bool(&rng) ? #"\path"q"# : "")
            + (PropGen.bool(&rng) ? "界" : "")
        let comment = PropGen.bool(&rng) ? PropGen.asciiString(lengthRange: 1 ... 10, using: &rng) : nil
        entries.append(VDFEntry(key: key, value: rawValue, comment: comment, useCRLF: PropGen.bool(&rng)))
        expectedNested[key.lowercased()] = .string(rawValue)
    }
    return VDFSample(rootKey: rootKey, entries: entries, expected: [rootKey.lowercased(): .object(expectedNested)])
}

private func shrinkVDFCase(_ sample: VDFSample) -> [VDFSample] {
    guard sample.entries.count > 1 else { return [] }
    let trimmed = Array(sample.entries.dropLast())
    var nested: [String: VDFValue] = [:]
    for entry in trimmed {
        nested[entry.key.lowercased()] = .string(entry.value)
    }
    return [
        VDFSample(rootKey: sample.rootKey, entries: trimmed, expected: [sample.rootKey.lowercased(): .object(nested)])
    ]
}

private func serializeVDF(_ sample: VDFSample, mixedCRLF: Bool) -> String {
    var lines: [String] = []
    lines.append("// header comment" + (mixedCRLF ? "\r\n" : "\n"))
    lines.append("\"\(sample.rootKey)\"" + (mixedCRLF ? "\r\n" : "\n"))
    lines.append("{" + (mixedCRLF ? "\r\n" : "\n"))
    for entry in sample.entries {
        let escaped = entry.value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let comment = entry.comment.map { " // \($0)" } ?? ""
        let ending = (mixedCRLF && entry.useCRLF) ? "\r\n" : "\n"
        lines.append("\t\"\(entry.key)\"\t\"\(escaped)\"\(comment)\(ending)")
    }
    lines.append("}" + (mixedCRLF ? "\r\n" : "\n"))
    return lines.joined()
}

private struct VDFErrorSample {
    let document: String
    let expectedLine: Int
    let unterminated: Bool
}

private func generateVDFErrorCase(_ rng: inout SeededRNG) -> VDFErrorSample {
    let prefixLines = PropGen.int(in: 0 ... 15, using: &rng)
    var doc = ""
    for idx in 0 ..< prefixLines {
        let sep = PropGen.bool(&rng) ? "\r\n" : "\n"
        if PropGen.bool(&rng) {
            doc += "// comment \(idx)\(sep)"
        } else {
            doc += "\"k\(idx)\" \"v\(idx)\"\(sep)"
        }
    }
    let unterminated = PropGen.bool(&rng)
    let sep = PropGen.bool(&rng) ? "\r\n" : "\n"
    if unterminated {
        doc += "\"unterminated\(sep)\"next\" \"ok\""
    } else {
        doc += "baretoken\(sep)"
    }
    return VDFErrorSample(document: doc, expectedLine: prefixLines + 1, unterminated: unterminated)
}

private struct TasklistRow {
    let name: String
    let pid: Int32
    let mem: String
}

private func generateTasklistCase(_ rng: inout SeededRNG) -> [TasklistRow] {
    let count = PropGen.int(in: 1 ... 10, using: &rng)
    let nameParts = ["game", "big,app", "app\"quote", "space app", "steam_helper"]
    return (0 ..< count).map { _ in
        let prefix = PropGen.pick(from: nameParts, using: &rng)
        let suffix = PropGen.asciiString(lengthRange: 1 ... 4, using: &rng)
        let pid = PropGen.int32(in: 1 ... 99_999, using: &rng)
        let thousands = PropGen.int(in: 1 ... 999, using: &rng)
        let ones = PropGen.int(in: 100 ... 999, using: &rng)
        return TasklistRow(name: "\(prefix)_\(suffix).exe", pid: pid, mem: "\(thousands),\(ones) K")
    }
}

private func renderTasklistCSV(_ rows: [TasklistRow]) -> String {
    var lines = ["\"Image Name\",\"PID\",\"Session Name\",\"Session#\",\"Mem Usage\""]
    for row in rows {
        let escapedName = row.name.replacingOccurrences(of: "\"", with: "\"\"")
        lines.append("\"\(escapedName)\",\"\(row.pid)\",\"Console\",\"0\",\"\(row.mem)\"")
        if row.pid % 2 == 0 {
            lines.append("\"broken\",\"not_a_pid\",\"Console\",\"0\",\"10 K\"")
        }
    }
    return lines.joined(separator: "\n")
}

private struct ShellLinkPathSample {
    let drivePrefix: String
    let segments: [String]
    let trailingJunk: [UInt8]
}

private func generateShellLinkPath(_ rng: inout SeededRNG) -> ShellLinkPathSample {
    let drive = PropGen.bool(&rng) ? "C:" : "c:"
    let depth = PropGen.int(in: 1 ... 3, using: &rng)
    var segments: [String] = []
    for _ in 0 ..< depth {
        let part = PropGen.asciiString(lengthRange: 2 ... 6, using: &rng)
            + (PropGen.bool(&rng) ? "界" : "")
        segments.append(part)
    }
    segments.append(PropGen.executableName(using: &rng))
    let junkLen = PropGen.int(in: 0 ... 8, using: &rng)
    let junk = (0 ..< junkLen).map { _ in UInt8(PropGen.int(in: 1 ... 250, using: &rng)) }
    return ShellLinkPathSample(drivePrefix: drive, segments: segments, trailingJunk: junk)
}

@MainActor
private func verifyShellLink(_ sample: ShellLinkPathSample) throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appending(path: "prop-lnk-\(UUID().uuidString)")
    let bottleURL = tempDir.appending(path: "Bottle")
    try FileManager.default.createDirectory(at: bottleURL.appending(path: "drive_c"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let relative = sample.segments.joined(separator: "\\")
    let windowsPath = "\(sample.drivePrefix)\\\(relative)"
    var pathData = try #require(windowsPath.data(using: .utf16LittleEndian))
    pathData.append(contentsOf: [0x00, 0x00])
    pathData.append(contentsOf: sample.trailingJunk)

    let headerSize: UInt32 = 0x24
    let linkInfoSize = headerSize + UInt32(pathData.count)
    var data = Data()
    for value: UInt32 in [linkInfoSize, headerSize, 0x01, 0, 0, 0, 0, headerSize, 0] {
        data.append(contentsOf: withUnsafeBytes(of: value.littleEndian) { Array($0) })
    }
    data.append(pathData)

    let fileURL = tempDir.appending(path: "shortcut.bin")
    try data.write(to: fileURL)
    let handle = try FileHandle(forReadingFrom: fileURL)
    defer { try? handle.close() }

    let bottle = Bottle(bottleUrl: bottleURL)
    var offset: UInt64 = 0
    let info = LinkInfo(handle: handle, bottle: bottle, offset: &offset)
    let expected = bottleURL.appending(path: "drive_c/\(sample.segments.joined(separator: "/"))")
    try requireProperty(
        info.program?.url.path(percentEncoded: false) == expected.path(percentEncoded: false),
        "LinkInfo resolved \(String(describing: info.program?.url.path(percentEncoded: false)))"
    )
    try requireProperty(offset == UInt64(linkInfoSize), "Offset mismatch")
}

private func generateMalformedPE(_ rng: inout SeededRNG) -> Data {
    var bytes = Data(repeating: 0, count: 0x300)
    bytes[0] = 0x4D
    bytes[1] = 0x5A
    bytes[0x3C] = 0x80
    bytes[0x80] = 0x50
    bytes[0x81] = 0x45
    bytes[0x86] = 1
    bytes[0x94] = 0xF0

    let kind = PropGen.int(in: 0 ... 2, using: &rng)
    if kind == 0 {
        let badMagic = PropGen.pick(from: [UInt16(0x0000), 0x0107, 0x020A, 0xFFFF], using: &rng)
        bytes[0x98] = UInt8(badMagic & 0xFF)
        bytes[0x99] = UInt8(badMagic >> 8)
        return bytes
    }
    if kind == 1 {
        bytes[0x98] = 0x0B
        bytes[0x99] = 0x02
        bytes[0x104] = 2
        let highRVA = PropGen.uint32(in: 0xFFFF_F000 ... UInt32.max, using: &rng)
        writeUInt32LE(highRVA, into: &bytes, at: 0x110)
        writeUInt32LE(0x200, into: &bytes, at: 0x190)
        writeUInt32LE(highRVA, into: &bytes, at: 0x194)
        return bytes
    }
    let truncLen = PropGen.int(in: 0 ... 160, using: &rng)
    return Data((0 ..< truncLen).map { _ in UInt8(PropGen.int(in: 0 ... 255, using: &rng)) })
}

private func writeUInt32LE(_ value: UInt32, into data: inout Data, at offset: Int) {
    let little = value.littleEndian
    withUnsafeBytes(of: little) { raw in
        for idx in 0 ..< 4 {
            data[offset + idx] = raw[idx]
        }
    }
}

private func generateInvalidBitmapParams(_ rng: inout SeededRNG) -> BitmapHeaderParams {
    var params = BitmapHeaderParams()
    params.width = PropGen.pick(from: [Int32(16), 32, 0, -1, 100_000], using: &rng)
    if params.width > 0 && params.width <= 65_536 {
        params.height = PropGen.pick(from: [Int32.min, 0, Int32.max, -(1 << 20), 1 << 20], using: &rng)
    } else {
        params.height = PropGen.pick(from: [Int32(16), Int32.min, 0], using: &rng)
    }
    params.bitCount = PropGen.pick(from: [UInt16(1), 4, 8, 24, 32], using: &rng)
    return params
}

private struct SyncJSONCase {
    let json: String
    let expected: EnhancedSync?
}

private func generateSyncJSONCase(_ rng: inout SeededRNG) -> SyncJSONCase {
    let rawChoice = PropGen.pick(from: ["none", "esync", "msync", "unknown", ""], using: &rng)
    let expected: EnhancedSync? = switch rawChoice {
    case "none": EnhancedSync.none
    case "esync": .esync
    case "msync": .msync
    default: nil
    }
    let dxvk = PropGen.bool(&rng)
    let metalHud = PropGen.bool(&rng)
    let json = #"{"dxvk": \#(dxvk), "enhancedSync": "\#(rawChoice)", "metalHud": \#(metalHud)}"#
    return SyncJSONCase(json: json, expected: expected)
}

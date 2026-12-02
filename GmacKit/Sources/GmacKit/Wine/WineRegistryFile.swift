//
//  WineRegistryFile.swift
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

import Darwin
import Foundation

/// Parsed index of a Wine `.reg` hive (`user.reg` or `system.reg`) backed by
/// raw UTF-8 bytes.
///
/// The initial pass scans only section headers (`[...]`) using byte offsets
/// without eagerly allocating strings or dictionaries for tens of thousands of
/// unused COM/CLSID keys in `system.reg`. Individual sections are decoded lazily
/// when queried.
struct WineRegistrySnapshot: Sendable {
    private let data: Data
    private let sectionRanges: [String: [Range<Int>]]

    var sectionKeys: Dictionary<String, [Range<Int>]>.Keys {
        sectionRanges.keys
    }

    func readValue(subkeyLowercased: String, valueName: String) -> String? {
        parseSection(subkeyLowercased: subkeyLowercased, collectOriginalNames: false)?
            .entries[valueName.lowercased()]
    }

    func valueNames(subkeyLowercased: String) -> Set<String>? {
        parseSection(subkeyLowercased: subkeyLowercased, collectOriginalNames: true)?
            .originalNames
    }

    func entries(subkeyLowercased: String) -> [String: String]? {
        parseSection(subkeyLowercased: subkeyLowercased, collectOriginalNames: false)?
            .entries
    }

    static func parse(_ text: String) -> WineRegistrySnapshot {
        parse(Data(text.utf8))
    }

    static func parse(_ data: Data) -> WineRegistrySnapshot {
        guard !data.isEmpty else {
            return WineRegistrySnapshot(data: data, sectionRanges: [:])
        }

        var sectionRanges: [String: [Range<Int>]] = [:]
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var cursor = hasUTF8BOM(base: base, count: count) ? 3 : 0
            var currentSection: String?
            var currentBodyStart = cursor

            while cursor < count {
                let line = nextTrimmedLine(base: base, cursor: &cursor, limit: count)
                guard line.trimmedStart < line.lineEnd, base[line.trimmedStart] == 0x5B else {
                    continue
                }
                if let active = currentSection {
                    sectionRanges[active, default: []].append(currentBodyStart ..< line.lineStart)
                }
                let afterBracket = line.trimmedStart + 1
                if let closePtr = memchr(base.advanced(by: afterBracket), 0x5D, line.lineEnd - afterBracket) {
                    let closeIdx = UnsafeRawPointer(closePtr) - UnsafeRawPointer(base)
                    let key = decodeSectionHeader(base: base, start: afterBracket, end: closeIdx)
                    currentSection = key
                    currentBodyStart = cursor
                    sectionRanges[key] = sectionRanges[key] ?? []
                } else {
                    currentSection = nil
                    currentBodyStart = cursor
                }
            }

            if let active = currentSection {
                sectionRanges[active, default: []].append(currentBodyStart ..< count)
            }
        }

        return WineRegistrySnapshot(data: data, sectionRanges: sectionRanges)
    }

    private struct TrimmedLine {
        let lineStart: Int
        let trimmedStart: Int
        let lineEnd: Int
    }

    private static func hasUTF8BOM(base: UnsafePointer<UInt8>, count: Int) -> Bool {
        count >= 3 && base[0] == 0xEF && base[1] == 0xBB && base[2] == 0xBF
    }

    private static func nextTrimmedLine(
        base: UnsafePointer<UInt8>,
        cursor: inout Int,
        limit: Int
    ) -> TrimmedLine {
        let lineStart = cursor
        let lineEnd: Int
        if let newlinePtr = memchr(base.advanced(by: cursor), 0x0A, limit - cursor) {
            lineEnd = UnsafeRawPointer(newlinePtr) - UnsafeRawPointer(base)
            cursor = lineEnd + 1
        } else {
            lineEnd = limit
            cursor = limit
        }
        var trimmedStart = lineStart
        while trimmedStart < lineEnd, base[trimmedStart] == 0x20 || base[trimmedStart] == 0x09 {
            trimmedStart += 1
        }
        return TrimmedLine(lineStart: lineStart, trimmedStart: trimmedStart, lineEnd: lineEnd)
    }

    private func parseSection(
        subkeyLowercased: String,
        collectOriginalNames: Bool
    ) -> (entries: [String: String], originalNames: Set<String>)? {
        guard let ranges = sectionRanges[subkeyLowercased] else {
            return nil
        }

        var entries: [String: String] = [:]
        var originalNames: Set<String> = []

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            for range in ranges {
                var cursor = range.lowerBound
                while cursor < range.upperBound {
                    let line = Self.nextTrimmedLine(base: base, cursor: &cursor, limit: range.upperBound)
                    guard line.trimmedStart < line.lineEnd,
                          base[line.trimmedStart] == 0x22,
                          let parsed = Self.parseNameValue(base: base, start: line.trimmedStart, end: line.lineEnd)
                    else { continue }
                    if collectOriginalNames {
                        originalNames.insert(parsed.name)
                    }
                    entries[parsed.name.lowercased()] = parsed.value
                }
            }
        }

        return (entries, originalNames)
    }

    private static func decodeSectionHeader(base: UnsafePointer<UInt8>, start: Int, end: Int) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(end - start)
        var hasNonASCII = false
        var idx = start

        while idx < end {
            var byte = base[idx]
            if byte == 0x5C, idx + 1 < end, base[idx + 1] == 0x5C {
                bytes.append(0x5C)
                idx += 2
                continue
            }
            if byte >= 0x80 {
                hasNonASCII = true
            } else if byte >= 0x41, byte <= 0x5A {
                byte &+= 32
            }
            bytes.append(byte)
            idx += 1
        }

        let decoded = String(bytes: bytes, encoding: .utf8) ?? ""
        return hasNonASCII ? decoded.lowercased() : decoded
    }

    private static func parseNameValue(
        base: UnsafePointer<UInt8>,
        start: Int,
        end: Int
    ) -> (name: String, value: String)? {
        var cursor = start + 1
        var escaping = false
        var nameEnd: Int?

        while cursor < end {
            let byte = base[cursor]
            if !escaping, byte == 0x22 {
                nameEnd = cursor
                cursor += 1
                break
            }
            escaping = !escaping && byte == 0x5C
            cursor += 1
        }

        guard let closingQuote = nameEnd, cursor < end, base[cursor] == 0x3D else {
            return nil
        }

        var valStart = cursor + 1
        var valEnd = end
        while valEnd > valStart,
              base[valEnd - 1] == 0x20 || base[valEnd - 1] == 0x09 || base[valEnd - 1] == 0x0D {
            valEnd -= 1
        }
        while valStart < valEnd, base[valStart] == 0x20 || base[valStart] == 0x09 {
            valStart += 1
        }

        if valEnd - valStart >= 2, base[valStart] == 0x22, base[valEnd - 1] == 0x22 {
            valStart += 1
            valEnd -= 1
        }

        let nameBuffer = UnsafeBufferPointer(start: base.advanced(by: start + 1), count: closingQuote - (start + 1))
        let valueBuffer = UnsafeBufferPointer(start: base.advanced(by: valStart), count: valEnd - valStart)
        guard let name = String(bytes: nameBuffer, encoding: .utf8),
              let value = String(bytes: valueBuffer, encoding: .utf8)
        else { return nil }
        return (name, value)
    }
}

private struct RegistryCacheEntry {
    let size: off_t
    let mtimeSec: Int
    let mtimeNsec: Int
    let snapshot: WineRegistrySnapshot
    var lastAccessed: Date
}

private final class RegistrySnapshotCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: RegistryCacheEntry] = [:]
    private let maxEntries = 6

    func snapshot(for url: URL) -> WineRegistrySnapshot? {
        let path = url.path(percentEncoded: false)
        var fileStat = stat()
        guard stat(path, &fileStat) == 0 else {
            return nil
        }
        let size = fileStat.st_size
        let mtimeSec = fileStat.st_mtimespec.tv_sec
        let mtimeNsec = fileStat.st_mtimespec.tv_nsec
        let now = Date()

        lock.lock()
        if var existing = entries[path],
           existing.size == size,
           existing.mtimeSec == mtimeSec,
           existing.mtimeNsec == mtimeNsec {
            existing.lastAccessed = now
            entries[path] = existing
            lock.unlock()
            return existing.snapshot
        }
        lock.unlock()

        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        let parsed = WineRegistrySnapshot.parse(data)

        lock.lock()
        if entries.count >= maxEntries,
           let oldestKey = entries.min(by: { $0.value.lastAccessed < $1.value.lastAccessed })?.key {
            entries.removeValue(forKey: oldestKey)
        }
        entries[path] = RegistryCacheEntry(
            size: size,
            mtimeSec: mtimeSec,
            mtimeNsec: mtimeNsec,
            snapshot: parsed,
            lastAccessed: now
        )
        lock.unlock()
        return parsed
    }
}

/// Reads registry values straight from a prefix's `.reg` files, so callers
/// that cannot afford a Wine process (checks, previews) still see the
/// current state.
public enum WineRegistryFile {
    private static let cache = RegistrySnapshotCache()

    static func snapshot(bottleURL: URL, hiveFileName: String) -> WineRegistrySnapshot? {
        cache.snapshot(for: bottleURL.appending(path: hiveFileName))
    }

    public static func readValue(bottleURL: URL, key: String, valueName: String) -> String? {
        guard let target = targetHiveAndSubkey(for: key),
              let snap = snapshot(bottleURL: bottleURL, hiveFileName: target.hiveFileName)
        else {
            return nil
        }
        return snap.readValue(subkeyLowercased: target.subkeyLowercased, valueName: valueName)
    }

    /// The names of the values set directly under `key`, or `nil` when the
    /// hive's `.reg` file is missing or unreadable.
    static func valueNames(bottleURL: URL, key: String) -> Set<String>? {
        guard let target = targetHiveAndSubkey(for: key),
              let snap = snapshot(bottleURL: bottleURL, hiveFileName: target.hiveFileName)
        else {
            return nil
        }
        return snap.valueNames(subkeyLowercased: target.subkeyLowercased) ?? []
    }

    private static func targetHiveAndSubkey(for key: String) -> (hiveFileName: String, subkeyLowercased: String)? {
        let lower = key.lowercased()
        let hiveFileName: String
        let subkey: String
        if lower.hasPrefix("hkcu\\") {
            hiveFileName = "user.reg"
            subkey = String(lower.dropFirst("hkcu\\".count))
        } else if lower.hasPrefix("hkey_current_user\\") {
            hiveFileName = "user.reg"
            subkey = String(lower.dropFirst("hkey_current_user\\".count))
        } else if lower.hasPrefix("hklm\\") {
            hiveFileName = "system.reg"
            subkey = String(lower.dropFirst("hklm\\".count))
        } else if lower.hasPrefix("hkey_local_machine\\") {
            hiveFileName = "system.reg"
            subkey = String(lower.dropFirst("hkey_local_machine\\".count))
        } else {
            return nil
        }
        return (hiveFileName, subkey)
    }
}

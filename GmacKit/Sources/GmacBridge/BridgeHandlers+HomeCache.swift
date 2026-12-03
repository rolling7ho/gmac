//
//  BridgeHandlers+HomeCache.swift
//  GmacBridge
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
import GmacKit

private final class ConcurrentSlotBuffer<Element: Sendable>: @unchecked Sendable {
    private let pointer: UnsafeMutablePointer<Element?>
    let count: Int

    init(count: Int) {
        self.count = count
        self.pointer = .allocate(capacity: count)
        self.pointer.initialize(repeating: nil, count: count)
    }

    deinit {
        pointer.deinitialize(count: count)
        pointer.deallocate()
    }

    func set(_ value: Element, at index: Int) {
        pointer[index] = value
    }

    func results() -> [Element] {
        (0 ..< count).compactMap { pointer[$0] }
    }
}

func concurrentMapPreservingOrder<Input: Sendable, Output: Sendable>(
    _ items: [Input],
    transform: @Sendable (Input) -> Output
) -> [Output] {
    guard items.count > 1 else {
        return items.map(transform)
    }
    let buffer = ConcurrentSlotBuffer<Output>(count: items.count)
    DispatchQueue.concurrentPerform(iterations: items.count) { index in
        buffer.set(transform(items[index]), at: index)
    }
    return buffer.results()
}

/// Memoizes `home.summary` across repeated navigation/focus refreshes using POSIX `stat()`
/// timestamps and sizes so idle reloads skip VDF parsing and image decoding.
@MainActor
final class HomeSummaryCache {
    static let shared = HomeSummaryCache()

    struct StatStamp: Equatable, Sendable {
        let exists: Bool
        let sec: Int
        let nsec: Int
        let size: Int64
    }

    private var cachedFingerprint: [String: StatStamp]?
    private var cachedResponse: JSONValue?

    private init() {}

    func invalidate() {
        cachedFingerprint = nil
        cachedResponse = nil
    }

    func lookup(matching fingerprint: [String: StatStamp]) -> JSONValue? {
        guard let cachedFingerprint, cachedFingerprint == fingerprint else {
            return nil
        }
        return cachedResponse
    }

    func store(fingerprint: [String: StatStamp], response: JSONValue) {
        cachedFingerprint = fingerprint
        cachedResponse = response
    }

    nonisolated static func computeFingerprint(for bottleURLs: [URL]) -> [String: StatStamp] {
        var result: [String: StatStamp] = [:]
        recordStat(BottleData.bottleEntriesDir, into: &result)
        recordStat(BottleData.containerDir.appending(path: "pc-icons.json"), into: &result)

        for bottleURL in bottleURLs {
            recordBottleInputs(at: bottleURL, into: &result)
        }
        return result
    }

    private nonisolated static func recordBottleInputs(at bottleURL: URL, into result: inout [String: StatStamp]) {
        recordStat(bottleURL.appending(path: "Metadata.plist"), into: &result)

        let programSettingsDir = bottleURL.appending(path: "Program Settings")
        recordDirectoryEntries(
            at: programSettingsDir,
            matchingSuffix: ".playtime.plist",
            into: &result
        )

        guard let steamRoot = SteamLibrary.detectInstall(bottleURL: bottleURL) else {
            return
        }

        let steamAppsDir = steamRoot.appending(path: "steamapps")
        recordStat(steamAppsDir.appending(path: "libraryfolders.vdf"), into: &result)
        recordDirectoryEntries(
            at: steamAppsDir,
            matchingPrefix: "appmanifest_",
            matchingSuffix: ".acf",
            into: &result
        )

        let userdataDir = steamRoot.appending(path: "userdata")
        recordStat(userdataDir, into: &result)
        let fileManager = FileManager.default
        if let accountDirs = try? fileManager.contentsOfDirectory(
            at: userdataDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for accountDir in accountDirs {
                let configFile = accountDir.appending(path: "config").appending(path: "localconfig.vdf")
                recordStat(configFile, into: &result)
            }
        }

        let libraryCacheDir = steamRoot.appending(path: "appcache").appending(path: "librarycache")
        recordStat(libraryCacheDir, into: &result)
    }

    private nonisolated static func recordDirectoryEntries(
        at directory: URL,
        matchingPrefix prefix: String? = nil,
        matchingSuffix suffix: String,
        into result: inout [String: StatStamp]
    ) {
        recordStat(directory, into: &result)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        else {
            return
        }
        for entry in entries {
            let name = entry.lastPathComponent
            if let prefix, !name.hasPrefix(prefix) {
                continue
            }
            if name.hasSuffix(suffix) {
                recordStat(entry, into: &result)
            }
        }
    }

    private nonisolated static func recordStat(_ url: URL, into result: inout [String: StatStamp]) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        result[path] = statStamp(path: path)
    }

    private nonisolated static func statStamp(path: String) -> StatStamp {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return StatStamp(exists: false, sec: 0, nsec: 0, size: 0)
        }
        return StatStamp(
            exists: true,
            sec: Int(info.st_mtimespec.tv_sec),
            nsec: Int(info.st_mtimespec.tv_nsec),
            size: Int64(info.st_size)
        )
    }
}

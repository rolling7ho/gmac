//
//  BridgeHandlers+LiveStatus.swift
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

private final class LiveBottleNameCache: @unchecked Sendable {
    private struct Entry {
        let size: off_t
        let mtimeSec: Int
        let mtimeNsec: Int
        let name: String
    }

    static let shared = LiveBottleNameCache()

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func availableBottles() -> [(url: URL, name: String)] {
        let paths = BottleData().paths
        var result: [(url: URL, name: String)] = []
        result.reserveCapacity(paths.count)
        for bottleURL in paths {
            guard let name = bottleNameIfAvailable(at: bottleURL) else {
                continue
            }
            result.append((bottleURL, name))
        }
        return result
    }

    private func bottleNameIfAvailable(at bottleURL: URL) -> String? {
        let metadataURL = bottleURL.appending(path: "Metadata").appendingPathExtension("plist")
        let metadataPath = metadataURL.path(percentEncoded: false)
        var fileStat = stat()
        guard stat(metadataPath, &fileStat) == 0 else {
            return nil
        }

        let size = fileStat.st_size
        let mtimeSec = fileStat.st_mtimespec.tv_sec
        let mtimeNsec = fileStat.st_mtimespec.tv_nsec

        lock.lock()
        if let cached = entries[metadataPath],
           cached.size == size,
           cached.mtimeSec == mtimeSec,
           cached.mtimeNsec == mtimeNsec {
            lock.unlock()
            return cached.name
        }
        lock.unlock()

        let name = (try? BottleSettings.decode(from: metadataURL).name)
            ?? bottleURL.lastPathComponent

        lock.lock()
        if entries.count > 256 {
            entries.removeAll(keepingCapacity: true)
        }
        entries[metadataPath] = Entry(size: size, mtimeSec: mtimeSec, mtimeNsec: mtimeNsec, name: name)
        lock.unlock()
        return name
    }
}

extension BridgeRouter {
    private struct TrackerSnapshot: Sendable {
        let isLaunching: Bool
        let isPrewarming: Bool
        let isPrewarmed: Bool
    }

    private struct BottleLiveInput: Sendable {
        let url: URL
        let name: String
        let tracker: TrackerSnapshot
    }

    /// Returns live runtime status for all available Spaces and Steam downloads
    /// from one cached-in-turn host process snapshot and read-only `.acf` scan.
    @MainActor
    func liveStatus() async -> JSONValue {
        let bottleEntries = LiveBottleNameCache.shared.availableBottles()
        let tracker = SteamLaunchTracker.shared
        let inputs = bottleEntries.map { entry in
            let canonical = Self.canonicalBottlePath(entry.url)
            return BottleLiveInput(
                url: entry.url,
                name: entry.name,
                tracker: TrackerSnapshot(
                    isLaunching: tracker.isLaunching(bottlePath: canonical),
                    isPrewarming: tracker.isPrewarming(bottlePath: canonical),
                    isPrewarmed: tracker.isPrewarmed(bottlePath: canonical)
                )
            )
        }

        return await Task.detached(priority: .utility) {
            Self.computeLiveStatus(inputs: inputs)
        }.value
    }

    private nonisolated static func computeLiveStatus(inputs: [BottleLiveInput]) -> JSONValue {
        let runtime = HostProcessInspector.hostRuntimeSummary(
            for: inputs.map(\.url), maxAge: HostProcessInspector.defaultTTL
        )
        let steamRunning = !runtime.steamPIDs.isEmpty
        let knownSteamPIDs = runtime.steamPIDs.union(runtime.webHelperPIDs)
        let steamUiReady = !runtime.webHelperPIDs.isEmpty && !visibleWindowOwnerPIDs(matching: knownSteamPIDs).isEmpty

        let spaceValues = inputs.map { input in
            buildLiveSpaceJSON(input: input, summary: runtime.perBottle[input.url])
        }
        let totalRunningSpaces = spaceValues.count { $0.isRunning }
        let totalActiveProcesses = spaceValues.reduce(0) { $0 + $1.activeProcessCount }
        let downloads = collectLiveDownloads(
            inputs: inputs,
            perBottle: runtime.perBottle,
            steamRunning: steamRunning
        )

        return .object([
            "spaces": .array(spaceValues.map(\.json)),
            "steamRunning": .bool(steamRunning),
            "steamUiReady": .bool(steamUiReady),
            "totalRunningSpaces": .int(totalRunningSpaces),
            "totalActiveProcesses": .int(totalActiveProcesses),
            "downloads": .array(downloads)
        ])
    }

    private nonisolated static func buildLiveSpaceJSON(
        input: BottleLiveInput,
        summary: HostProcessInspector.BottleRuntimeSummary?
    ) -> LiveSpaceEntry {
        let wineserverUp = summary?.wineserverUp ?? false
        let activeProcessCount = summary?.activeProcessCount ?? 0
        let activeProcesses = summary?.activeProcesses ?? []
        let isLaunching = input.tracker.isLaunching
        let isPrewarming = input.tracker.isPrewarming
        let isPrewarmed = input.tracker.isPrewarmed
        let isUnusedPrewarm = !isLaunching && (isPrewarming || (isPrewarmed && activeProcessCount == 0))
        let isRunning = (wineserverUp && !isUnusedPrewarm) || activeProcessCount > 0 || isLaunching

        let json: JSONValue = .object([
            "name": .string(input.name),
            "bottlePath": .string(input.url.path(percentEncoded: false)),
            "isRunning": .bool(isRunning),
            "activeProcessCount": .int(activeProcessCount),
            "activeProcesses": .array(activeProcesses.map { .string($0) }),
            "isLaunching": .bool(isLaunching),
            "isPrewarming": .bool(isPrewarming)
        ])
        return LiveSpaceEntry(isRunning: isRunning, activeProcessCount: activeProcessCount, json: json)
    }

    private struct LiveSpaceEntry {
        let isRunning: Bool
        let activeProcessCount: Int
        let json: JSONValue
    }

    private nonisolated static func collectLiveDownloads(
        inputs: [BottleLiveInput],
        perBottle: [URL: HostProcessInspector.BottleRuntimeSummary],
        steamRunning: Bool
    ) -> [JSONValue] {
        var result: [JSONValue] = []
        for input in inputs {
            let bottleSteamUp = steamRunning && (perBottle[input.url]?.steamRunning ?? false)
            let downloads = SteamLibrary.enumerateDownloads(bottleURL: input.url)
            for download in downloads {
                let total = Double(download.bytesToDownload)
                let downloaded = Double(download.bytesDownloaded)
                let progress = total > 0 ? min(1, max(0, downloaded / total)) : 0
                let isPaused = download.isPaused || !bottleSteamUp
                result.append(.object([
                    "bottleName": .string(input.name),
                    "bottlePath": .string(input.url.path(percentEncoded: false)),
                    "appId": .int(download.appId),
                    "name": .string(download.name),
                    "bytesDownloaded": .double(downloaded),
                    "bytesToDownload": .double(total),
                    "progress": .double(progress),
                    "isPaused": .bool(isPaused)
                ]))
            }
        }
        return result
    }
}

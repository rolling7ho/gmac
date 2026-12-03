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

import Foundation
import GmacKit

extension BridgeRouter {
    /// Returns live runtime status for all available Spaces and Steam downloads
    /// from one cached-in-turn host process snapshot and read-only `.acf` scan.
    @MainActor
    func liveStatus() async -> JSONValue {
        var bottlesList = BottleData()
        let bottles = bottlesList.loadBottles().filter(\.isAvailable)
        let (steamPIDs, webHelperPIDs) = HostProcessInspector.steamProcessIDs(maxAge: 0)
        let steamRunning = !steamPIDs.isEmpty
        let knownSteamPIDs = steamPIDs.union(webHelperPIDs)
        let steamUiReady = !webHelperPIDs.isEmpty && !visibleWindowOwnerPIDs(matching: knownSteamPIDs).isEmpty

        let spaceValues = bottles.map { buildLiveSpaceJSON(bottle: $0) }
        let totalRunningSpaces = spaceValues.count { $0.isRunning }
        let totalActiveProcesses = spaceValues.reduce(0) { $0 + $1.activeProcessCount }
        let downloads = collectLiveDownloads(bottles: bottles, steamRunning: steamRunning)

        return .object([
            "spaces": .array(spaceValues.map(\.json)),
            "steamRunning": .bool(steamRunning),
            "steamUiReady": .bool(steamUiReady),
            "totalRunningSpaces": .int(totalRunningSpaces),
            "totalActiveProcesses": .int(totalActiveProcesses),
            "downloads": .array(downloads)
        ])
    }

    @MainActor
    private func buildLiveSpaceJSON(bottle: Bottle) -> LiveSpaceEntry {
        let canonical = Self.canonicalBottlePath(bottle.url)
        let tracker = SteamLaunchTracker.shared
        let wineserverUp = HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) == true
        let activeProcessCount = HostProcessInspector.runningUserWineExeCount(inBottleAt: bottle.url)
        let activeProcesses = HostProcessInspector.runningUserWineExeNames(inBottleAt: bottle.url)
        let isLaunching = tracker.isLaunching(bottlePath: canonical)
        let isPrewarming = tracker.isPrewarming(bottlePath: canonical)
        let isPrewarmed = tracker.isPrewarmed(bottlePath: canonical)
        let isUnusedPrewarm = !isLaunching && (isPrewarming || (isPrewarmed && activeProcessCount == 0))
        let isRunning = (wineserverUp && !isUnusedPrewarm) || activeProcessCount > 0 || isLaunching

        let json: JSONValue = .object([
            "name": .string(bottle.settings.name),
            "bottlePath": .string(bottle.url.path(percentEncoded: false)),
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

    @MainActor
    private func collectLiveDownloads(bottles: [Bottle], steamRunning: Bool) -> [JSONValue] {
        var result: [JSONValue] = []
        for bottle in bottles {
            let bottleSteamUp = steamRunning && isSteamRunning(inBottleAt: bottle.url)
            let downloads = SteamLibrary.enumerateDownloads(bottleURL: bottle.url)
            for download in downloads {
                let total = Double(download.bytesToDownload)
                let downloaded = Double(download.bytesDownloaded)
                let progress = total > 0 ? min(1, max(0, downloaded / total)) : 0
                let isPaused = download.isPaused || !bottleSteamUp
                result.append(.object([
                    "bottleName": .string(bottle.settings.name),
                    "bottlePath": .string(bottle.url.path(percentEncoded: false)),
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

    private func isSteamRunning(inBottleAt bottleURL: URL) -> Bool {
        let names = HostProcessInspector.runningUserWineExeNames(inBottleAt: bottleURL)
        return names.contains { $0.lowercased() == "steam.exe" }
    }
}

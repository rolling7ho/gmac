//
//  HostProcessInspector+Summary.swift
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

extension HostProcessInspector {
    /// Background Wine system processes spawned automatically during `wineserver` boot.
    public static let wineSystemDaemons: Set<String> = [
        "services.exe",
        "winedevice.exe",
        "plugplay.exe",
        "svchost.exe",
        "rpcss.exe",
        "explorer.exe",
        "conhost.exe",
        "tabtip.exe"
    ]

    /// Returns the number of running Wine `.exe` processes on the host,
    /// optionally scoped to `bottleURL`.
    public static func runningWineExeCount(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> Int {
        countWineExes(inBottleAt: bottleURL, maxAge: maxAge, excluding: [])
    }

    /// Returns the number of running user/game Wine `.exe` processes on the host,
    /// excluding background Wine system daemons such as `services.exe` and `winedevice.exe`.
    public static func runningUserWineExeCount(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> Int {
        countWineExes(inBottleAt: bottleURL, maxAge: maxAge, excluding: wineSystemDaemons)
    }

    /// Returns the filenames (preserving case, sorted alphabetically) of running
    /// user/game Wine `.exe` processes on the host, excluding background Wine
    /// system daemons such as `services.exe` and `winedevice.exe`.
    public static func runningUserWineExeNames(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> [String] {
        let names = wineExeImageNames(
            inBottleAt: bottleURL,
            maxAge: maxAge,
            excluding: wineSystemDaemons
        )
        return Array(Set(names)).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    /// Returns PIDs of running `steam.exe` and `steamwebhelper.exe` processes from the host snapshot.
    public static func steamProcessIDs(
        maxAge: TimeInterval = defaultTTL
    ) -> (steam: Set<pid_t>, webHelper: Set<pid_t>) {
        var steam: Set<pid_t> = []
        var webHelper: Set<pid_t> = []
        for entry in snapshot(maxAge: maxAge) {
            let lower = entry.argv0.lowercased()
            let image = lower.split { $0 == "\\" || $0 == "/" }.last ?? Substring(lower)
            if image == "steam.exe" {
                steam.insert(entry.pid)
            } else if image == "steamwebhelper.exe" {
                webHelper.insert(entry.pid)
            }
        }
        return (steam, webHelper)
    }

    private static func countWineExes(
        inBottleAt bottleURL: URL?,
        maxAge: TimeInterval,
        excluding ignoredImages: Set<String>
    ) -> Int {
        wineExeImageNames(
            inBottleAt: bottleURL,
            maxAge: maxAge,
            excluding: ignoredImages
        ).count
    }

    private static func wineExeImageNames(
        inBottleAt bottleURL: URL?,
        maxAge: TimeInterval,
        excluding ignoredImages: Set<String>
    ) -> [String] {
        let targetPrefix = bottleURL.map(canonicalPath)
        return snapshot(maxAge: maxAge).compactMap { entry in
            let lowerArgv0 = entry.argv0.lowercased()
            guard lowerArgv0.hasSuffix(".exe") else { return nil }
            let imageName = entry.argv0.split { $0 == "\\" || $0 == "/" }.last.map(String.init) ?? entry.argv0
            if !ignoredImages.isEmpty, ignoredImages.contains(imageName.lowercased()) {
                return nil
            }
            if let targetPrefix {
                guard let rawPrefix = entry.winePrefix, !rawPrefix.isEmpty,
                      canonicalPath(URL(filePath: rawPrefix)) == targetPrefix
                else {
                    return nil
                }
            }
            return imageName
        }
    }

    public struct BottleRuntimeSummary: Sendable {
        public let wineserverUp: Bool
        public let activeProcessCount: Int
        public let activeProcesses: [String]
        public let steamRunning: Bool
    }

    public struct HostRuntimeSummary: Sendable {
        public let steamPIDs: Set<pid_t>
        public let webHelperPIDs: Set<pid_t>
        public let perBottle: [URL: BottleRuntimeSummary]
    }

    private struct PrefixBucket {
        var count = 0
        var names: Set<String> = []
        var steamRunning = false
    }

    private struct SummaryScanState {
        var steamPIDs: Set<pid_t> = []
        var webHelperPIDs: Set<pid_t> = []
        var wineserverPrefixes: Set<String> = []
        var userExesByPrefix: [String: PrefixBucket] = [:]
    }

    /// Computes Steam PIDs and per-bottle runtime summaries from one snapshot pass.
    public static func hostRuntimeSummary(
        for bottleURLs: [URL],
        maxAge: TimeInterval = defaultTTL
    ) -> HostRuntimeSummary {
        let targetPrefixes = Set(bottleURLs.map(canonicalPath))
        var state = SummaryScanState()
        for entry in snapshot(maxAge: maxAge) {
            accumulateRuntimeEntry(entry, targetPrefixes: targetPrefixes, state: &state)
        }

        var perBottle: [URL: BottleRuntimeSummary] = [:]
        perBottle.reserveCapacity(bottleURLs.count)
        for url in bottleURLs {
            let canonical = canonicalPath(url)
            let bucket = state.userExesByPrefix[canonical]
            let sortedNames = bucket.map {
                $0.names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            } ?? []
            perBottle[url] = BottleRuntimeSummary(
                wineserverUp: state.wineserverPrefixes.contains(canonical),
                activeProcessCount: bucket?.count ?? 0,
                activeProcesses: sortedNames,
                steamRunning: bucket?.steamRunning ?? false
            )
        }

        return HostRuntimeSummary(
            steamPIDs: state.steamPIDs,
            webHelperPIDs: state.webHelperPIDs,
            perBottle: perBottle
        )
    }

    private static func accumulateRuntimeEntry(
        _ entry: Entry,
        targetPrefixes: Set<String>,
        state: inout SummaryScanState
    ) {
        let imageName = entry.argv0.split { $0 == "\\" || $0 == "/" }.last.map(String.init) ?? entry.argv0
        let lowerImage = imageName.lowercased()
        if lowerImage == "steam.exe" {
            state.steamPIDs.insert(entry.pid)
        } else if lowerImage == "steamwebhelper.exe" {
            state.webHelperPIDs.insert(entry.pid)
        }

        if isWineserverEntry(entry) {
            if let rawPrefix = entry.winePrefix, !rawPrefix.isEmpty {
                state.wineserverPrefixes.insert(canonicalPath(rawPrefix))
            }
            return
        }

        guard lowerImage.hasSuffix(".exe"),
              !wineSystemDaemons.contains(lowerImage),
              let rawPrefix = entry.winePrefix,
              !rawPrefix.isEmpty
        else {
            return
        }

        let canonical = canonicalPath(rawPrefix)
        guard targetPrefixes.contains(canonical) else {
            return
        }
        var bucket = state.userExesByPrefix[canonical] ?? PrefixBucket()
        bucket.count += 1
        bucket.names.insert(imageName)
        if lowerImage == "steam.exe" {
            bucket.steamRunning = true
        }
        state.userExesByPrefix[canonical] = bucket
    }
}

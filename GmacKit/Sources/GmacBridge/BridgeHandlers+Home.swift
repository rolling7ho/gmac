//
//  BridgeHandlers+Home.swift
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

private struct BottleHomeInput: Sendable {
    let url: URL
    let name: String
    let pinned: [LibraryEntry]
}

private struct BottleScanContext {
    let bottleURL: URL
    let bottleName: String
    let bottlePath: String
    let steamRoot: URL?
    let steamGames: [Int: SteamGame]
    let steamPlaytime: [Int: SteamPlaytime]
    let appIDByName: [String: Int]
    let artworkIndex: SteamArtworkIndex?
}

private struct LauncherDescriptor {
    let id: String
    let name: String
    let launcherType: LauncherType
}

private struct DetectedLauncherInfo: Sendable {
    let bottleName: String
    let bottlePath: String
    let executablePath: String
}

private struct HomeAggregation: Sendable {
    let totalPlaytimeSeconds: TimeInterval
    let lastTwoWeeksSeconds: TimeInterval
    let gamesInstalled: Int
    let pcsCount: Int
    let hoursHistory: [StatPointRecord]
    let recentHoursHistory: [StatPointRecord]
    let gamesHistory: [StatPointRecord]
    let continuePlaying: HomeGameRecord?
    let recentlyPlayed: [HomeGameRecord]
    let allGames: [HomeGameRecord]
    let launchers: [String: DetectedLauncherInfo]
}

extension BridgeRouter {
    private static let supportedHomeLaunchers: [LauncherDescriptor] = [
        LauncherDescriptor(id: "steam", name: "Steam", launcherType: .steam),
        LauncherDescriptor(id: "epicGames", name: "Epic Games Store", launcherType: .epicGames),
        LauncherDescriptor(id: "battleNet", name: "Battle.net", launcherType: .battleNet),
        LauncherDescriptor(id: "eaApp", name: "EA App", launcherType: .eaApp),
        LauncherDescriptor(id: "rockstar", name: "Rockstar Games", launcherType: .rockstar),
        LauncherDescriptor(id: "ubisoft", name: "Ubisoft Connect", launcherType: .ubisoft)
    ]

    /// The largest source artwork file to read. Downscaling happens after
    /// decoding, so this only rejects pathological files.
    private static let maxArtworkBytes = 32 * 1_024 * 1_024

    /// The longest edge of an encoded artwork image, in pixels.
    ///
    /// The summary ships up to three images per installed game. At full size a
    /// large library produced tens of megabytes of base64 on every browse; the
    /// screens never draw them larger than this, so decoding and re-encoding
    /// once keeps the payload proportional to what is shown.
    private static let maxArtworkPixelSize = 1_024

    @MainActor
    func homeSummary() async -> JSONValue {
        let bottleURLs = BottleData().paths.filter { path in
            let metadataPath = path
                .appending(path: "Metadata")
                .appendingPathExtension("plist")
                .path(percentEncoded: false)
            return FileManager.default.fileExists(atPath: metadataPath)
        }
        let fingerprint = await Task.detached(priority: .userInitiated) {
            HomeSummaryCache.computeFingerprint(for: bottleURLs)
        }.value
        if let cached = HomeSummaryCache.shared.lookup(matching: fingerprint) {
            return cached
        }

        let inputs = bottleURLs.map { url in
            let bottle = Bottle(bottleUrl: url, isAvailable: true)
            return BottleHomeInput(
                url: bottle.url,
                name: bottle.settings.name,
                pinned: PinnedLibrarySource.items(inBottleAt: bottle.url, settings: bottle.settings)
            )
        }

        let aggregation = await Task.detached(priority: .userInitiated) {
            Self.aggregateHome(inputs: inputs)
        }.value

        let launcherEntries = Self.encodeLaunchers(detected: aggregation.launchers)

        let response: JSONValue = .object([
            "stats": .object([
                "totalPlaytimeSeconds": .double(aggregation.totalPlaytimeSeconds),
                "lastTwoWeeksSeconds": .double(aggregation.lastTwoWeeksSeconds),
                "gamesInstalled": .int(aggregation.gamesInstalled),
                "pcsCount": .int(aggregation.pcsCount),
                "hoursHistory": .array(aggregation.hoursHistory.map { $0.toJSON() }),
                "recentHoursHistory": .array(aggregation.recentHoursHistory.map { $0.toJSON() }),
                "gamesHistory": .array(aggregation.gamesHistory.map { $0.toJSON() })
            ]),
            "continuePlaying": aggregation.continuePlaying?.toJSON() ?? .null,
            "recentlyPlayed": .array(aggregation.recentlyPlayed.map { $0.toJSON() }),
            "allGames": .array(aggregation.allGames.map { $0.toJSON() }),
            "launchers": .array(launcherEntries)
        ])
        HomeSummaryCache.shared.store(fingerprint: fingerprint, response: response)
        return response
    }

    @MainActor
    func launchHomeItem(requestID: Int, params: [String: JSONValue]) async throws -> JSONValue {
        guard let rawBottlePath = params["bottlePath"]?.stringValue, !rawBottlePath.isEmpty else {
            throw BridgeError.invalidParams("Missing Space path.")
        }
        guard let launchKind = params["launchKind"]?.stringValue else {
            throw BridgeError.invalidParams("Missing launch kind.")
        }

        let targetCanonical = Self.canonicalBottlePath(URL(filePath: rawBottlePath))
        var bottlesList = BottleData()
        guard let bottle = bottlesList.loadBottles().first(where: {
            Self.canonicalBottlePath($0.url) == targetCanonical
        }) else {
            throw BridgeError.operationFailed("Space not found.")
        }
        await SteamLaunchTracker.shared.awaitActivePrewarm(forBottlePath: targetCanonical)
        SteamLaunchTracker.shared.clearPrewarmed(bottlePath: targetCanonical)
        HomeSummaryCache.shared.invalidate()

        let launchKey = try Self.homeLaunchKey(launchKind: launchKind, params: params)
        let outcome = try await SteamLaunchTracker.shared.runSerializedLaunch(
            bottlePath: targetCanonical,
            key: launchKey
        ) {
            try await dispatchHomeLaunch(
                requestID: requestID, launchKind: launchKind, params: params, bottle: bottle
            )
        }
        switch outcome {
        case let .completed(result):
            return result
        case .coalesced:
            return .object(["launched": .bool(true), "alreadyLaunching": .bool(true)])
        }
    }

    private static func aggregateHome(inputs: [BottleHomeInput]) -> HomeAggregation {
        var allGames: [HomeGameRecord] = []
        var detectedLaunchers: [String: DetectedLauncherInfo] = [:]

        let bottleScans = concurrentMapPreservingOrder(inputs) { scanBottleForHome($0) }

        for bottleScan in bottleScans {
            allGames.append(contentsOf: bottleScan.games)
            for (launcherID, info) in bottleScan.launchers where detectedLaunchers[launcherID] == nil {
                detectedLaunchers[launcherID] = info
            }
        }

        let sortedGames = allGames.sorted(by: compareGamesForHome)
        let heroGame = sortedGames.first
        let recentGames = Array(sortedGames.dropFirst().prefix(6))
        let totalSeconds = sortedGames.reduce(0) { $0 + $1.totalPlaytimeSeconds }
        let twoWeekSeconds = sortedGames.reduce(0) { $0 + $1.lastTwoWeeksSeconds }

        return HomeAggregation(
            totalPlaytimeSeconds: totalSeconds,
            lastTwoWeeksSeconds: twoWeekSeconds,
            gamesInstalled: sortedGames.count,
            pcsCount: inputs.count,
            hoursHistory: buildCumulativeHistory(
                games: sortedGames,
                totalHours: totalSeconds / 3_600
            ),
            recentHoursHistory: buildRecentHistory(
                games: sortedGames,
                twoWeekHours: twoWeekSeconds / 3_600
            ),
            gamesHistory: buildGamesHistory(totalGames: sortedGames.count),
            continuePlaying: heroGame,
            recentlyPlayed: recentGames,
            allGames: sortedGames,
            launchers: detectedLaunchers
        )
    }

    private static func scanBottleForHome(
        _ input: BottleHomeInput
    ) -> (games: [HomeGameRecord], launchers: [String: DetectedLauncherInfo]) {
        let bottlePath = input.url.path(percentEncoded: false)
        let steamRoot = SteamLibrary.detectInstall(bottleURL: input.url)
        let installed = SteamLibrary.enumerate(bottleURL: input.url)
        let steamGames = Dictionary(
            installed.map { ($0.appId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let steamPlaytime = (!installed.isEmpty ? steamRoot.map(SteamPlaytimeReader.read(steamRoot:)) : nil) ?? [:]
        let appIDs = Set(steamGames.keys)
        let artworkIndex = !installed.isEmpty
            ? steamRoot.map { SteamArtworkIndex.cached(steamRoot: $0, appIDs: appIDs) }
            : nil
        let appIDByName = Dictionary(
            steamGames.values.map { ($0.name.lowercased(), $0.appId) },
            uniquingKeysWith: { first, _ in first }
        )
        let context = BottleScanContext(
            bottleURL: input.url,
            bottleName: input.name,
            bottlePath: bottlePath,
            steamRoot: steamRoot,
            steamGames: steamGames,
            steamPlaytime: steamPlaytime,
            appIDByName: appIDByName,
            artworkIndex: artworkIndex
        )

        let entries = LibraryCatalogue.merge([
            input.pinned,
            SteamLibrarySource.entries(
                games: installed, bottleURL: input.url, steamRoot: steamRoot, index: artworkIndex
            )
        ])
        let filteredEntries = entries.filter { !$0.isLauncher }
        let games = concurrentMapPreservingOrder(filteredEntries) { entry in
            buildGameRecord(entry: entry, context: context)
        }
        let launchers = scanLaunchers(input: input, bottlePath: bottlePath, steamRoot: steamRoot)
        return (games, launchers)
    }

    private static func scanLaunchers(
        input: BottleHomeInput,
        bottlePath: String,
        steamRoot: URL?
    ) -> [String: DetectedLauncherInfo] {
        var launchers: [String: DetectedLauncherInfo] = [:]
        if let steamRoot {
            let steamExe = steamRoot.appending(path: "steam.exe").path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: steamExe) {
                launchers["steam"] = DetectedLauncherInfo(
                    bottleName: input.name,
                    bottlePath: bottlePath,
                    executablePath: steamExe
                )
            }
        }
        for entry in input.pinned where entry.isLauncher {
            if let launcher = entry.launcher,
               case let .program(exeURL) = entry.launch,
               let descriptorID = launcherID(for: launcher),
               launchers[descriptorID] == nil {
                launchers[descriptorID] = DetectedLauncherInfo(
                    bottleName: input.name,
                    bottlePath: bottlePath,
                    executablePath: exeURL.path(percentEncoded: false)
                )
            }
        }
        return launchers
    }

    private static func buildGameRecord(
        entry: LibraryEntry,
        context: BottleScanContext
    ) -> HomeGameRecord {
        let twoWeeksAgo = Date.now.addingTimeInterval(-14 * 24 * 3_600)
        var resolvedAppID: Int?
        var program: ProgramPlaytime?
        var programRecent: TimeInterval = 0
        var launchKind = "program"
        var programPath: String?

        switch entry.launch {
        case let .steam(appID):
            launchKind = "steam"
            resolvedAppID = appID
        case let .program(programURL):
            launchKind = "program"
            programPath = programURL.path(percentEncoded: false)
            let file = programURL.lastPathComponent
            let loaded = PlaytimeStore.loadWithHistory(for: file, in: context.bottleURL)
            program = loaded.playtime
            let history = loaded.history ?? RunLogStore.load(for: file, in: context.bottleURL)
            programRecent = history.entries.reduce(0) { sum, run in
                guard let end = run.endTime, end > twoWeeksAgo else { return sum }
                return sum + end.timeIntervalSince(max(run.startTime, twoWeeksAgo))
            }
            resolvedAppID = context.appIDByName[entry.name.lowercased()]
        }

        let steam = resolvedAppID.flatMap { context.steamPlaytime[$0] }
        let game = resolvedAppID.flatMap { context.steamGames[$0] }
        let total = max(steam?.total ?? 0, program?.total ?? 0)
        let lastTwoWeeks = max(steam?.lastTwoWeeks ?? 0, programRecent)
        let lastPlayed = [steam?.lastPlayed, program?.lastPlayed, game?.manifest.lastPlayed]
            .compactMap { $0 }
            .max()
        let (portraitURL, logoURL) = artworkLinks(for: resolvedAppID, index: context.artworkIndex)

        return HomeGameRecord(
            id: entry.id,
            name: entry.name,
            bottleName: context.bottleName,
            bottlePath: context.bottlePath,
            launchKind: launchKind,
            steamAppId: launchKind == "steam" ? resolvedAppID : nil,
            programPath: programPath,
            totalPlaytimeSeconds: total,
            lastTwoWeeksSeconds: lastTwoWeeks,
            lastPlayed: lastPlayed,
            artworkDataUrl: encodeArtworkDataURL(entry.artworkURL),
            portraitArtworkDataUrl: encodeArtworkDataURL(portraitURL),
            logoDataUrl: encodeArtworkDataURL(logoURL)
        )
    }

    private static func artworkLinks(
        for appID: Int?, index: SteamArtworkIndex?
    ) -> (portrait: URL?, logo: URL?) {
        guard let appID, let index else { return (nil, nil) }
        return (index.iconArtworkURL(appID: appID), index.logoURL(appID: appID))
    }

    private static func compareGamesForHome(_ lhs: HomeGameRecord, _ rhs: HomeGameRecord) -> Bool {
        switch (lhs.lastPlayed, rhs.lastPlayed) {
        case let (left?, right?) where left != right:
            return left > right
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        default:
            if lhs.totalPlaytimeSeconds != rhs.totalPlaytimeSeconds {
                return lhs.totalPlaytimeSeconds > rhs.totalPlaytimeSeconds
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func encodeLaunchers(detected: [String: DetectedLauncherInfo]) -> [JSONValue] {
        let installed = supportedHomeLaunchers.filter { detected[$0.id] != nil }
        let uninstalled = supportedHomeLaunchers.filter { detected[$0.id] == nil }
        return (installed + uninstalled).map { descriptor in
            let info = detected[descriptor.id]
            return .object([
                "id": .string(descriptor.id),
                "name": .string(descriptor.name),
                "installed": .bool(info != nil),
                "bottleName": info.map { .string($0.bottleName) } ?? .null,
                "bottlePath": info.map { .string($0.bottlePath) } ?? .null,
                "executablePath": info.map { .string($0.executablePath) } ?? .null
            ])
        }
    }

    private static func launcherID(for launcher: LauncherType) -> String? {
        supportedHomeLaunchers.first { $0.launcherType == launcher }?.id
    }

    private static func encodeArtworkDataURL(_ url: URL?) -> String? {
        guard let url else { return nil }
        return artworkDataURLCache.value(
            for: url, maxBytes: maxArtworkBytes, maxPixelSize: maxArtworkPixelSize
        )
    }

    /// Caches encoded artwork between summary requests. See ``ArtworkDataURLCache``.
    private static let artworkDataURLCache = ArtworkDataURLCache()
}

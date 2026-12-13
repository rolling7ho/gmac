//
//  BridgeHandlers+Settings.swift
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

extension BridgeRouter {
    static var bridgeLogsFolder: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appending(path: "Logs")
            .appending(path: Bundle.gmacBundleIdentifier)
    }

    func getAppSettings() -> JSONValue {
        encodeAppSettings()
    }

    func updateAppSettings(params: [String: JSONValue]) -> JSONValue {
        let defaults = UserDefaults.standard
        applyGeneralDefaultsPatch(params: params, defaults: defaults)
        applyGamingAndUpdateDefaultsPatch(params: params, defaults: defaults)
        return encodeAppSettings()
    }

    private func applyGeneralDefaultsPatch(params: [String: JSONValue], defaults: UserDefaults) {
        if let askQuit = params["askBeforeQuitting"]?.boolValue {
            defaults.set(!askQuit, forKey: "skipQuitConfirmation")
        }
        if let menuBar = params["showMenuBarExtra"]?.boolValue {
            defaults.set(menuBar, forKey: "showMenuBarExtra")
        }
        if let terminal = params["preferredTerminal"]?.stringValue {
            defaults.set(terminal, forKey: "preferredTerminal")
        }
        if let winPretty = params["defaultWinVersion"]?.stringValue,
           let parsedWin = Self.parseWinVersion(winPretty) {
            defaults.set(parsedWin.rawValue, forKey: "defaultWinVersion")
        }
        if let pcsLocation = params["defaultPcsLocation"]?.stringValue, !pcsLocation.isEmpty {
            defaults.set(URL(filePath: pcsLocation), forKey: "defaultBottleLocation")
        }
    }

    private func applyGamingAndUpdateDefaultsPatch(params: [String: JSONValue], defaults: UserDefaults) {
        if let steamAtLaunch = params["openSteamAtLaunch"]?.boolValue {
            defaults.set(steamAtLaunch, forKey: "openSteamAtLaunch")
        }
        if let gameMode = params["gameModeEnabled"]?.boolValue {
            defaults.set(gameMode, forKey: WineGameMode.enabledDefaultsKey)
            WineGameMode.apply()
        }
        if let fitNotch = params["fitBelowNotch"]?.boolValue {
            defaults.set(fitNotch, forKey: WineGameMode.fitBelowNotchDefaultsKey)
            WineGameMode.apply()
        }
        if let backend = params["defaultGraphicsBackend"]?.stringValue {
            defaults.set(backend, forKey: "defaultGraphicsBackend")
        }
        if let retention = params["logRetentionDays"]?.intValue {
            defaults.set(retention, forKey: "logRetentionDays")
        }
        if let autoApp = params["autoCheckAppUpdates"]?.boolValue {
            defaults.set(autoApp, forKey: "SUEnableAutomaticChecks")
        }
        if let autoEngine = params["autoCheckEngineUpdates"]?.boolValue {
            defaults.set(autoEngine, forKey: "checkGmacWineUpdates")
        }
    }

    func clearShaderCaches() async -> JSONValue {
        var bottlesList = BottleData()
        let bottles = await MainActor.run {
            bottlesList.loadBottles().filter(\.isAvailable)
        }
        for bottle in bottles {
            await MainActor.run {
                let canonical = Self.canonicalBottlePath(bottle.url)
                SteamLaunchTracker.shared.clearLaunching(bottlePath: canonical)
                SteamLaunchTracker.shared.clearPrewarmed(bottlePath: canonical)
            }
            await Wine.stopBottleGracefully(bottle: bottle)
        }

        await Task.detached(priority: .utility) {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
            if length > 1, length <= buffer.count,
               let rawDir = String(
                   bytes: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) },
                   encoding: .utf8
               )?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawDir.isEmpty {
                let userCacheRoot = URL(fileURLWithPath: rawDir)
                for subDir in ["d3dm", "dxmt"] {
                    let cacheSubDir = userCacheRoot.appending(path: subDir)
                    if FileManager.default.fileExists(atPath: cacheSubDir.path(percentEncoded: false)) {
                        try? FileManager.default.removeItem(at: cacheSubDir)
                    }
                }
            }

            let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            if let gmacShaderCache = cachesRoot?
                .appending(path: Bundle.gmacBundleIdentifier)
                .appending(path: "ShaderCache"),
                FileManager.default.fileExists(atPath: gmacShaderCache.path(percentEncoded: false)) {
                try? FileManager.default.removeItem(at: gmacShaderCache)
            }
        }.value

        return .object(["cleared": .bool(true)])
    }

    func pruneLogs() async -> JSONValue {
        let defaults = UserDefaults.standard
        let retentionDays = defaults.object(forKey: "logRetentionDays") as? Int ?? 7
        guard retentionDays > 0 else {
            return .object(["deletedCount": .int(0)])
        }

        let cutoffDate = Date.now.addingTimeInterval(-TimeInterval(retentionDays) * 86_400)
        let folder = Self.bridgeLogsFolder
        let deletedCount = await Task.detached(priority: .utility) {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
            )) ?? []

            var deleted = 0
            for item in items {
                let values = try? item.resourceValues(
                    forKeys: [.contentModificationDateKey, .isRegularFileKey]
                )
                if values?.isRegularFile == true,
                   let modified = values?.contentModificationDate,
                   modified < cutoffDate {
                    if (try? FileManager.default.removeItem(at: item)) != nil {
                        deleted += 1
                    }
                }
            }
            return deleted
        }.value
        return .object(["deletedCount": .int(deletedCount)])
    }

    func checkUpdates(params: [String: JSONValue]) async -> JSONValue {
        let currentAppVersion = params["currentAppVersion"]?.stringValue ?? "0.1.0"
        async let engineUpdateTask = GmacWineInstaller.shouldUpdateGmacWine()

        let feedURL = URL(string: "https://rolling7ho.github.io/gmac/appcast.xml")
        async let appcastDataTask: (Data, URLResponse)? = {
            guard let feedURL else { return nil }
            return try? await URLSession.shared.data(from: feedURL)
        }()

        let (engineNeedsUpdate, latestEngineSemver) = await engineUpdateTask
        let currentEngineVersion = GmacWineInstaller.gmacWineVersion()?.description
        let latestEngineVersion = latestEngineSemver.description

        var latestAppVersion: String?
        var appReleaseTitle: String?
        var appReleaseURL: String?

        if let (data, _) = await appcastDataTask,
           let xml = String(data: data, encoding: .utf8) {
            let parsed = Self.parseAppcastFirstItem(xml: xml)
            latestAppVersion = parsed.version
            appReleaseTitle = parsed.title
            appReleaseURL = parsed.url
        }

        let appUpdateAvailable = latestAppVersion.map {
            Self.isVersion($0, newerThan: currentAppVersion)
        } ?? false

        return .object([
            "appUpdateAvailable": .bool(appUpdateAvailable),
            "currentAppVersion": .string(currentAppVersion),
            "latestAppVersion": latestAppVersion.map { .string($0) } ?? .null,
            "appReleaseTitle": appReleaseTitle.map { .string($0) } ?? .null,
            "appReleaseUrl": appReleaseURL.map { .string($0) } ?? .null,
            "engineUpdateAvailable": .bool(engineNeedsUpdate),
            "currentEngineVersion": currentEngineVersion.map { .string($0) } ?? .null,
            "latestEngineVersion": .string(latestEngineVersion)
        ])
    }

    @MainActor
    func runningBottlesSummary() async -> JSONValue {
        var bottlesList = BottleData()
        let bottles = bottlesList.loadBottles().filter(\.isAvailable)
        let tracker = SteamLaunchTracker.shared
        var runningNames: [String] = []
        for bottle in bottles where await Wine.isWineserverRunning(for: bottle) {
            let canonical = Self.canonicalBottlePath(bottle.url)
            let isUnusedPrewarm = !tracker.isLaunching(bottlePath: canonical) && (
                tracker.isPrewarming(bottlePath: canonical)
                    || (tracker.isPrewarmed(bottlePath: canonical)
                        && HostProcessInspector.runningUserWineExeCount(inBottleAt: bottle.url, maxAge: 0) == 0)
            )
            if !isUnusedPrewarm {
                runningNames.append(bottle.settings.name)
            }
        }
        return .object([
            "runningCount": .int(runningNames.count),
            "runningBottles": .array(runningNames.map { .string($0) })
        ])
    }

    @MainActor
    func killAllBottles() async -> JSONValue {
        var bottlesList = BottleData()
        let bottles = bottlesList.loadBottles().filter(\.isAvailable)
        var stoppedCount = 0
        for bottle in bottles {
            let canonical = Self.canonicalBottlePath(bottle.url)
            SteamLaunchTracker.shared.clearLaunching(bottlePath: canonical)
            SteamLaunchTracker.shared.clearPrewarmed(bottlePath: canonical)
            await Wine.stopBottleGracefully(bottle: bottle)
            stoppedCount += 1
        }
        return .object(["stoppedCount": .int(stoppedCount)])
    }

    private struct AppcastFeedItem {
        let version: String?
        let title: String?
        let url: String?
    }

    private static func parseAppcastFirstItem(xml: String) -> AppcastFeedItem {
        guard let itemStart = xml.range(of: "<item>"),
              let itemEnd = xml.range(of: "</item>", range: itemStart.upperBound ..< xml.endIndex)
        else {
            return AppcastFeedItem(version: nil, title: nil, url: nil)
        }
        let itemSlice = String(xml[itemStart.upperBound ..< itemEnd.lowerBound])
        let version = extractXMLTag("sparkle:shortVersionString", in: itemSlice)
        let title = extractXMLTag("title", in: itemSlice)
        let url = extractEnclosureURL(in: itemSlice)
        return AppcastFeedItem(version: version, title: title, url: url)
    }

    private static func extractXMLTag(_ tag: String, in content: String) -> String? {
        guard let open = content.range(of: "<\(tag)>"),
              let close = content.range(of: "</\(tag)>", range: open.upperBound ..< content.endIndex)
        else {
            return nil
        }
        return String(content[open.upperBound ..< close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractEnclosureURL(in content: String) -> String? {
        guard let encRange = content.range(of: "<enclosure"),
              let urlKey = content.range(of: "url=\"", range: encRange.upperBound ..< content.endIndex),
              let urlEnd = content.range(of: "\"", range: urlKey.upperBound ..< content.endIndex)
        else {
            return nil
        }
        return String(content[urlKey.upperBound ..< urlEnd.lowerBound])
    }

    private static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        func parseComponents(_ version: String) -> [Int] {
            var trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
                trimmed.removeFirst()
            }
            return trimmed.split(separator: ".").map { component in
                let digits = component.prefix(while: \.isNumber)
                return Int(digits) ?? 0
            }
        }
        let lhs = parseComponents(candidate)
        let rhs = parseComponents(current)
        let count = max(lhs.count, rhs.count)
        for index in 0 ..< count {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right {
                return left > right
            }
        }
        return false
    }

    private func encodeAppSettings() -> JSONValue {
        let defaults = UserDefaults.standard
        let askBeforeQuitting = !defaults.bool(forKey: "skipQuitConfirmation")
        let showMenuBarExtra = defaults.bool(forKey: "showMenuBarExtra")
        let preferredTerminal = defaults.string(forKey: "preferredTerminal") ?? "terminal"
        let winRaw = defaults.string(forKey: "defaultWinVersion") ?? WinVersion.win10.rawValue
        let defaultWinVersion = (WinVersion(rawValue: winRaw) ?? .win10).pretty()
        let defaultPcsLocation = (
            defaults.url(forKey: "defaultBottleLocation") ?? BottleData.defaultBottleDir
        ).path(percentEncoded: false)
        let openSteamAtLaunch = defaults.bool(forKey: "openSteamAtLaunch")
        let gameModeEnabled = defaults.object(forKey: WineGameMode.enabledDefaultsKey) as? Bool ?? true
        let fitBelowNotch = defaults.bool(forKey: WineGameMode.fitBelowNotchDefaultsKey)
        let defaultGraphicsBackend = defaults.string(forKey: "defaultGraphicsBackend") ?? "recommended"
        let logRetentionDays = defaults.object(forKey: "logRetentionDays") as? Int ?? 7
        let autoCheckAppUpdates = defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true
        let autoCheckEngineUpdates = defaults.object(forKey: "checkGmacWineUpdates") as? Bool ?? true

        return .object([
            "askBeforeQuitting": .bool(askBeforeQuitting),
            "showMenuBarExtra": .bool(showMenuBarExtra),
            "preferredTerminal": .string(preferredTerminal),
            "defaultWinVersion": .string(defaultWinVersion),
            "defaultPcsLocation": .string(defaultPcsLocation),
            "logsFolder": .string(Self.bridgeLogsFolder.path(percentEncoded: false)),
            "openSteamAtLaunch": .bool(openSteamAtLaunch),
            "gameModeEnabled": .bool(gameModeEnabled),
            "fitBelowNotch": .bool(fitBelowNotch),
            "defaultGraphicsBackend": .string(defaultGraphicsBackend),
            "logRetentionDays": .int(logRetentionDays),
            "autoCheckAppUpdates": .bool(autoCheckAppUpdates),
            "autoCheckEngineUpdates": .bool(autoCheckEngineUpdates)
        ])
    }
}

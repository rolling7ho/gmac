//
//  Round6PerformanceTests.swift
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

@Suite("Round 6 performance optimizations")
final class Round6PerformanceTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "gmac_r6_perf_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    @Test("Wine.constructWineEnvironment sets DXMT_SHADER_CACHE_PATH when DXMT and shader cache are active")
    @MainActor
    func dxmtShaderCachePathInjection() throws {
        let bottleURL = tempRoot.appending(path: "DXMTCacheBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        bottle.settings.graphicsBackend = .dxmt
        bottle.settings.shaderCacheEnabled = true
        let dxmtEnv = Wine.constructWineEnvironment(for: bottle)
        let expectedSuffix = "/ShaderCache/\(bottleURL.lastPathComponent)/dxmt"
        #expect(dxmtEnv["DXMT_SHADER_CACHE"] == "1")
        #expect(dxmtEnv["DXMT_SHADER_CACHE_PATH"]?.hasPrefix("/") == true)
        #expect(dxmtEnv["DXMT_SHADER_CACHE_PATH"]?.hasPrefix("Z:") == false)
        #expect(dxmtEnv["DXMT_SHADER_CACHE_PATH"]?.hasSuffix(expectedSuffix) == true)

        bottle.settings.graphicsBackend = .dxvk
        var dxmtOverride = ProgramOverrides()
        dxmtOverride.graphicsBackend = .dxmt
        let programOverrideEnv = Wine.constructWineEnvironment(
            for: bottle,
            programOverrides: dxmtOverride
        )
        #expect(programOverrideEnv["DXMT_SHADER_CACHE"] == "1")
        #expect(programOverrideEnv["DXMT_SHADER_CACHE_PATH"]?.hasSuffix(expectedSuffix) == true)

        bottle.settings.shaderCacheEnabled = false
        let disabledEnv = Wine.constructWineEnvironment(
            for: bottle,
            programOverrides: dxmtOverride
        )
        #expect(disabledEnv["DXMT_SHADER_CACHE"] == "0")
        #expect(disabledEnv["DXMT_SHADER_CACHE_PATH"] == nil)

        // D3DMetal bottle with shader cache enabled still exports DXMT_SHADER_CACHE_PATH so
        // child games launched through Steam under GmacD3D12 inherit the bottle cache root.
        bottle.settings.graphicsBackend = .d3dMetal
        bottle.settings.shaderCacheEnabled = true
        let d3dMetalBottleEnv = Wine.constructWineEnvironment(for: bottle)
        #expect(d3dMetalBottleEnv["DXMT_SHADER_CACHE_PATH"]?.hasPrefix("/") == true)
        #expect(d3dMetalBottleEnv["DXMT_SHADER_CACHE_PATH"]?.hasSuffix(expectedSuffix) == true)
    }

    @Test("Wine.prepareStartupRegistry coalesces imports and memoizes repeated gaming launches")
    @MainActor
    func prepareStartupRegistryCoalescesAndMemoizes() async throws {
        let bottleURL = tempRoot.appending(path: "CoalesceBottle")
        let fontsDir = bottleURL.appending(path: "drive_c/windows/Fonts")
        try FileManager.default.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        try Data("font".utf8).write(to: fontsDir.appending(path: "SourceHanSans.ttc"))
        try "WINE REGISTRY Version 2\n\n".write(
            to: bottleURL.appending(path: "user.reg"),
            atomically: true,
            encoding: .utf8
        )

        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
        bottle.settings.nativeResolution = true
        defer { Wine.invalidateRecentGamingImport(for: bottleURL) }

        var importedDocs: [String] = []
        let recorder: Wine.RegistryImporter = { doc, _ in
            importedDocs.append(doc)
        }

        await Wine.prepareStartupRegistry(bottle: bottle, gameExecutables: ["game.exe"], importer: recorder)
        #expect(importedDocs.count == 1)
        #expect(importedDocs[0].contains(CJKFontReplacements.registryKey))
        #expect(importedDocs[0].contains(#""RetinaMode"="y""#))

        // Repeated identical launch before wineserver flushes user.reg reuses memoized gaming body
        // and only includes pending CJK aliases if still absent from user.reg.
        importedDocs.removeAll()
        try? FileManager.default.removeItem(at: fontsDir.appending(path: "SourceHanSans.ttc"))
        await Wine.prepareStartupRegistry(bottle: bottle, gameExecutables: ["game.exe"], importer: recorder)
        #expect(importedDocs.isEmpty)

        Wine.invalidateRecentGamingImport(for: bottleURL)
        await Wine.prepareStartupRegistry(bottle: bottle, gameExecutables: ["game.exe"], importer: recorder)
        #expect(importedDocs.count == 1)
        #expect(importedDocs[0].contains(#""RetinaMode"="y""#))
    }

    @Test("HostProcessInspector.runningUserWineExeCount excludes system daemons cleanly")
    func userWineExeCountExcludesDaemons() {
        #expect(HostProcessInspector.wineSystemDaemons.contains("services.exe"))
        #expect(HostProcessInspector.wineSystemDaemons.contains("winedevice.exe"))
        #expect(HostProcessInspector.wineSystemDaemons.contains("plugplay.exe"))
        #expect(HostProcessInspector.wineSystemDaemons.contains("svchost.exe"))

        let allCount = HostProcessInspector.runningWineExeCount(maxAge: 0)
        let userCount = HostProcessInspector.runningUserWineExeCount(maxAge: 0)
        #expect(userCount >= 0)
        #expect(userCount <= allCount)
    }

    @Test("Wine.syncEnvironment matches constructWineEnvironment sync primitives across sync modes")
    @MainActor
    func syncEnvironmentMatchesLaunchEnvironment() throws {
        let bottleURL = tempRoot.appending(path: "SyncEnvBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        bottle.settings.enhancedSync = .msync
        let msyncEnv = Wine.syncEnvironment(for: bottle)
        #expect(msyncEnv["WINEMSYNC"] == "1")
        #expect(msyncEnv["WINEESYNC"] == "1")

        bottle.settings.enhancedSync = .esync
        let esyncEnv = Wine.syncEnvironment(for: bottle)
        #expect(esyncEnv["WINEMSYNC"] == nil)
        #expect(esyncEnv["WINEESYNC"] == "1")

        for mode in [EnhancedSync.msync, .esync, .none] {
            bottle.settings.enhancedSync = mode
            let full = Wine.constructWineEnvironment(for: bottle)
            let expected = full.filter { Wine.syncEnvironmentKeys.contains($0.key) }
            #expect(Wine.syncEnvironment(for: bottle) == expected)
        }
    }

    @Test("Wine.prewarmEnvironment preserves WINEPREFIX and sync primitives while silencing WINEDEBUG")
    @MainActor
    func prewarmEnvironmentPreservesSyncAndPrefix() throws {
        let bottleURL = tempRoot.appending(path: "PrewarmEnvBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
        bottle.settings.enhancedSync = .msync

        let launchEnv = Wine.constructWineEnvironment(for: bottle)
        let prewarmEnv = Wine.prewarmEnvironment(for: bottle)

        #expect(prewarmEnv["WINEPREFIX"] == launchEnv["WINEPREFIX"])
        #expect(prewarmEnv["WINEDEBUG"] == "-all")
        for key in Wine.syncEnvironmentKeys {
            #expect(prewarmEnv[key] == launchEnv[key])
        }
    }

    @Test("SteamLauncher.ensureDownloadConfig writes optimized config only when absent")
    func steamDownloadConfigCreationAndPreservation() throws {
        let steamDir = tempRoot.appending(path: "SteamDownloadCfg")
        try FileManager.default.createDirectory(at: steamDir, withIntermediateDirectories: true)

        SteamLauncher.ensureDownloadConfig(steamRoot: steamDir)
        let cfgURL = steamDir.appending(path: "steam_dev.cfg")
        let created = try String(contentsOf: cfgURL, encoding: .utf8)
        #expect(created.contains("@nClientDownloadEnableHTTP2PlatformWindows 0"))
        #expect(created.contains("@fDownloadRateImprovementToAddAnotherConnection 1.0"))
        #expect(created.contains("@cMaxInitialDownloadSources 15"))

        let customContent = "@cMaxInitialDownloadSources 4\n"
        try customContent.write(to: cfgURL, atomically: true, encoding: .utf8)
        SteamLauncher.ensureDownloadConfig(steamRoot: steamDir)
        let preserved = try String(contentsOf: cfgURL, encoding: .utf8)
        #expect(preserved == customContent)
    }

    @Test("SteamLibrary.enumerateDownloads and HostProcessInspector exe list return consistent telemetry")
    func steamDownloadsAndUserExeNames() throws {
        let bottleURL = tempRoot.appending(path: "DownloadTelemetryBottle")
        let steamRoot = bottleURL.appending(path: "drive_c/Program Files (x86)/Steam")
        let steamApps = steamRoot.appending(path: "steamapps")
        try FileManager.default.createDirectory(at: steamApps, withIntermediateDirectories: true)
        FileManager.default.createFile(
            atPath: steamRoot.appending(path: "steam.exe").path(percentEncoded: false),
            contents: Data()
        )

        let acf = """
        "AppState"
        {
            "appid" "999001"
            "name" "Telemetry Test Game"
            "StateFlags" "1026"
            "installdir" "TelemetryTestGame"
            "BytesToDownload" "100000"
            "BytesDownloaded" "25000"
        }
        """
        try acf.write(
            to: steamApps.appending(path: "appmanifest_999001.acf"),
            atomically: true,
            encoding: .utf8
        )

        let downloads = SteamLibrary.enumerateDownloads(bottleURL: bottleURL)
        #expect(downloads.count == 1)
        let entry = try #require(downloads.first)
        #expect(entry.appId == 999_001)
        #expect(entry.name == "Telemetry Test Game")
        #expect(entry.bytesDownloaded == 25_000)
        #expect(entry.bytesToDownload == 100_000)
        #expect(entry.isPaused == true)

        let names = HostProcessInspector.runningUserWineExeNames(inBottleAt: bottleURL)
        #expect(names.isEmpty)
    }
}

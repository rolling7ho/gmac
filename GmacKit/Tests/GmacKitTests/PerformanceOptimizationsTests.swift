//
//  PerformanceOptimizationsTests.swift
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

@Suite("Performance optimizations")
final class PerformanceOptimizationsTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "gmac_perf_tests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    @Test("HostProcessInspector reads current process without spawning ps")
    func hostProcessInspectorFindsCurrentProcess() {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let entries = HostProcessInspector.readAllProcesses()
        #expect(!entries.isEmpty)
        #expect(entries.contains { $0.pid == currentPID })
    }

    @Test("WineRegistryFile.Snapshot parses case-insensitively and invalidates on change")
    func wineRegistrySnapshotParsesAndInvalidates() throws {
        let bottleURL = tempRoot.appending(path: "Bottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let userReg = bottleURL.appending(path: "user.reg")
        let macDriverKey = #"HKCU\Software\Wine\Mac Driver"#
        let desktopKey = #"HKCU\Control Panel\Desktop"#

        let initial = [
            "WINE REGISTRY Version 2",
            "",
            #"[Software\\Wine\\Mac Driver] 1700000000"#,
            #""RetinaMode"="y""#,
            #""LeftCommandIsCtrl"="Y""#,
            "",
            #"[Control Panel\\Desktop] 1700000000"#,
            #""LogPixels"=dword:000000c0"#,
            ""
        ].joined(separator: "\n")
        try initial.write(to: userReg, atomically: true, encoding: .utf8)

        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: macDriverKey, valueName: "RetinaMode") == "y")
        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: macDriverKey, valueName: "retinanode") == nil)
        #expect(
            WineRegistryFile.readValue(bottleURL: bottleURL, key: desktopKey, valueName: "logpixels")
                == "dword:000000c0"
        )
        #expect(
            WineRegistryFile.valueNames(bottleURL: bottleURL, key: macDriverKey)
                == Set(["RetinaMode", "LeftCommandIsCtrl"])
        )

        // Modify file size and content to verify cache invalidation.
        let updated = [
            "WINE REGISTRY Version 2",
            "",
            #"[Software\\Wine\\Mac Driver] 1700000001"#,
            #""RetinaMode"="n""#,
            #""LeftCommandIsCtrl"="Y""#,
            #""ScrollMomentum"="n""#,
            ""
        ].joined(separator: "\n")
        try updated.write(to: userReg, atomically: true, encoding: .utf8)

        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: macDriverKey, valueName: "RetinaMode") == "n")
        #expect(
            WineRegistryFile.valueNames(bottleURL: bottleURL, key: macDriverKey)
                == Set(["RetinaMode", "LeftCommandIsCtrl", "ScrollMomentum"])
        )
    }

    @Test("installFileIfContentDiffers skips identical files and replaces changed content")
    func installFileIfContentDiffersBehavior() throws {
        let src = tempRoot.appending(path: "src.dll")
        let dst = tempRoot.appending(path: "dst.dll")
        try Data("version-one".utf8).write(to: src)

        let firstInstall = try FileManager.default.installFileIfContentDiffers(at: dst, from: src)
        #expect(firstInstall)
        #expect(try Data(contentsOf: dst) == Data("version-one".utf8))

        let secondInstall = try FileManager.default.installFileIfContentDiffers(at: dst, from: src)
        #expect(!secondInstall)

        // Same byte length, different content, and updated mtime should trigger replacement.
        try Data("version-two".utf8).write(to: src)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(10)],
            ofItemAtPath: src.path(percentEncoded: false)
        )
        let thirdInstall = try FileManager.default.installFileIfContentDiffers(at: dst, from: src)
        #expect(thirdInstall)
        #expect(try Data(contentsOf: dst) == Data("version-two".utf8))
    }

    @Test("Wine.constructWineEnvironment sets shader cache and concurrent compilation variables")
    @MainActor
    func wineEnvironmentSetsPerformanceVariables() throws {
        let bottleURL = tempRoot.appending(path: "EnvBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        bottle.settings.graphicsBackend = .dxmt
        bottle.settings.shaderCacheEnabled = true
        let dxmtEnv = Wine.constructWineEnvironment(for: bottle)
        #expect(dxmtEnv["MVK_CONFIG_SHOULD_MAXIMIZE_CONCURRENT_COMPILATION"] == "1")
        #expect(dxmtEnv["MVK_CONFIG_USE_COMMAND_POOLING"] == "1")
        #expect(dxmtEnv["MVK_CONFIG_PERFORMANCE_TRACKING"] == "0")
        #expect(dxmtEnv["MTL_SHADER_VALIDATION"] == "0")
        #expect(dxmtEnv["DXVK_LOG_LEVEL"] == "error")
        #expect(dxmtEnv["DXMT_LOG_LEVEL"] == "error")
        #expect(dxmtEnv["DXMT_SHADER_CACHE"] == "1")
        #expect(dxmtEnv["DXVK_STATE_CACHE_PATH"]?.hasPrefix("Z:") == true)

        bottle.settings.graphicsBackend = .dxvk
        bottle.settings.shaderCacheEnabled = false
        let disabledEnv = Wine.constructWineEnvironment(for: bottle)
        #expect(disabledEnv["DXVK_STATE_CACHE"] == "0")
        #expect(disabledEnv["DXMT_SHADER_CACHE"] == "0")
        #expect(disabledEnv["DXVK_STATE_CACHE_PATH"] == nil)
    }

    @Test("SteamArtworkIndex.cached returns artwork and refreshes when librarycache updates")
    func steamArtworkIndexCachedRefreshes() throws {
        let steamRoot = tempRoot.appending(path: "Steam")
        let cacheDir = steamRoot.appending(path: "appcache/librarycache")
        let appDir = cacheDir.appending(path: "12345")
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        let headerURL = appDir.appending(path: "header.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: headerURL)

        let first = SteamArtworkIndex.cached(steamRoot: steamRoot)
        #expect(first.artworkURL(appID: 12_345)?.lastPathComponent == "header.jpg")

        // Adding another app folder updates librarycache's mtime and invalidates cache.
        let secondAppDir = cacheDir.appending(path: "67890")
        try FileManager.default.createDirectory(at: secondAppDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(2)],
            ofItemAtPath: cacheDir.path(percentEncoded: false)
        )
        let secondHeader = secondAppDir.appending(path: "header.jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: secondHeader)

        let refreshed = SteamArtworkIndex.cached(steamRoot: steamRoot)
        #expect(refreshed.artworkURL(appID: 67_890)?.lastPathComponent == "header.jpg")
    }

    @Test("Wine.isAlreadyImported overlays multiple recent scopes across sequential launches")
    @MainActor
    func isAlreadyImportedTracksMultipleScopes() throws {
        let bottleURL = tempRoot.appending(path: "ImportScopeBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
        defer { Wine.recentImportedScopes[bottle.url] = nil }

        let steamScope = (
            key: #"HKCU\Software\Wine\AppDefaults\steam.exe\DllOverrides"#,
            overrides: ["d3d11": "n,b", "dxgi": "n,b"]
        )
        let cmdScope = (
            key: #"HKCU\Software\Wine\AppDefaults\cmd.exe\DllOverrides"#,
            overrides: ["d3d12": "n,b"]
        )

        #expect(!Wine.isAlreadyImported("", scopes: [steamScope], bottle: bottle))

        Wine.recordImportedScopes([steamScope], bottle: bottle)
        #expect(Wine.isAlreadyImported("", scopes: [steamScope], bottle: bottle))

        Wine.recordImportedScopes([cmdScope], bottle: bottle)
        #expect(Wine.isAlreadyImported("", scopes: [steamScope], bottle: bottle))
        #expect(Wine.isAlreadyImported("", scopes: [cmdScope], bottle: bottle))
        #expect(Wine.isAlreadyImported("", scopes: [steamScope, cmdScope], bottle: bottle))

        let changedSteam = (key: steamScope.key, overrides: ["d3d11": "b"])
        #expect(!Wine.isAlreadyImported("", scopes: [changedSteam], bottle: bottle))

        let unrecordedScope = (
            key: #"HKCU\Software\Wine\AppDefaults\Launcher.exe\DllOverrides"#,
            overrides: ["d3d11": "n,b"]
        )
        #expect(!Wine.isAlreadyImported("", scopes: [steamScope, unrecordedScope], bottle: bottle))
    }

    @Test("WineRegistrySnapshot handles UTF-8 BOM, CRLF, duplicate sections, non-ASCII, and large hives")
    func wineRegistrySnapshotHandlesEdgeCasesAndLargeHives() throws {
        let bottleURL = tempRoot.appending(path: "LargeRegBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let sysReg = bottleURL.appending(path: "system.reg")

        var content = "\u{FEFF}WINE REGISTRY Version 2\r\n\r\n"
        content += "[Software\\\\Wine\\\\DupTest] 1700000000\r\n"
        content += "\"First\"=\"one\"\r\n"
        content += "\"Shared\"=\"stale\"\r\n\r\n"
        for idx in 0 ..< 8_000 {
            content += "[Software\\\\Classes\\\\CLSID\\\\{\(idx)-0000-0000-0000-000000000001}] 1700000000\r\n"
            content += "@=\"UnusedClass\(idx)\"\r\n"
            content += "\"ThreadingModel\"=\"Both\"\r\n\r\n"
        }
        content += "[Software\\\\Wine\\\\DupTest] 1700000005\r\n"
        content += "\"Shared\"=\"fresh\"\r\n\r\n"
        content += "[Software\\\\テスト\\\\NonASCII] 1700000006\r\n"
        content += "\"キー\"=\"値\"\r\n"

        try Data(content.utf8).write(to: sysReg)

        let dup = #"HKLM\Software\Wine\DupTest"#
        let nonASCII = #"HKLM\Software\テスト\NonASCII"#
        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: dup, valueName: "First") == "one")
        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: dup, valueName: "Shared") == "fresh")
        #expect(WineRegistryFile.valueNames(bottleURL: bottleURL, key: dup) == Set(["First", "Shared"]))
        #expect(WineRegistryFile.readValue(bottleURL: bottleURL, key: nonASCII, valueName: "キー") == "値")
    }

    @Test("SteamPlaytimeReader.records caches parsed VDF records and invalidates on change")
    func steamPlaytimeReaderCachesAndInvalidates() throws {
        let configURL = tempRoot.appending(path: "localconfig.vdf")
        let vdfForPlaytime: (Int) -> String = { minutes in
            [
                "\"UserLocalConfigStore\"", "{",
                "\"Software\"", "{",
                "\"Valve\"", "{",
                "\"Steam\"", "{",
                "\"apps\"", "{",
                "\"730\"", "{", "\"Playtime\" \"\(minutes)\"", "}",
                "}", "}", "}", "}", "}"
            ].joined(separator: "\n")
        }
        try Data(vdfForPlaytime(120).utf8).write(to: configURL)

        let first = SteamPlaytimeReader.records(in: configURL)
        #expect(first.count == 1)
        #expect(first.first?.appID == 730)
        #expect(first.first?.total == 7_200)
        #expect(SteamPlaytimeReader.records(in: configURL) == first)

        try Data(vdfForPlaytime(150).utf8).write(to: configURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(2)],
            ofItemAtPath: configURL.path(percentEncoded: false)
        )
        #expect(SteamPlaytimeReader.records(in: configURL).first?.total == 9_000)
    }

    @Test("Wine.listProcesses short-circuits idle bottles without spawning tasklist.exe")
    @MainActor
    func listProcessesShortCircuitsIdleBottle() async throws {
        let idleBottleURL = tempRoot.appending(path: "IdleBottle")
        try FileManager.default.createDirectory(at: idleBottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: idleBottleURL, inFlight: false, isAvailable: true)

        let processes = try await Wine.listProcesses(for: bottle)
        #expect(processes.isEmpty)
    }

    @Test("Steam browsing lag defaults set H264HWAccel=0 and managed steamwebhelper DXVK config")
    @MainActor
    func steamBrowsingLagDefaults() throws {
        let bottleURL = tempRoot.appending(path: "SteamTuningBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        #expect(Wine.steamVideoDecodeDefault(bottle: bottle).contains("\"H264HWAccel\"=dword:00000000"))

        bottle.settings.detectedLauncher = .steam
        let managedEnv = Wine.constructWineEnvironment(for: bottle)
        let confPath = managedEnv["DXVK_CONFIG_FILE"]
        #expect(confPath?.hasSuffix("steamwebhelper-dxvk.conf") == true)
        if let rawPath = confPath?.dropFirst(2) {
            let contents = try String(contentsOfFile: String(rawPath), encoding: .utf8)
            for required in [
                "[steamwebhelper.exe]",
                "dxgi.syncInterval = 0",
                "dxgi.numBackBuffers = 3",
                "d3d11.cachedDynamicResources = a",
                "d3d11.relaxedBarriers = True",
                "dxvk.enableAsync = True"
            ] {
                #expect(contents.contains(required))
            }
            #expect(!contents.contains("dxgi.maxFrameLatency = 1"))
            #expect(!contents.contains("dxgi.maxFrameRate = 60"))
        }
    }
}

//
//  GameDBPresetAndAutoTuningTests.swift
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

@Suite("GameDB presets and auto-tuned runtime defaults")
final class GameDBPresetAndAutoTuningTests {
    private let tempRoot: URL

    init() throws {
        self.tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "gmac_gamedb_autotune_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: self.tempRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: self.tempRoot)
    }

    @Test("Expanded GameDB has unique IDs, unique Steam App IDs, and valid D3D12 presets")
    func expandedGameDBIntegrity() {
        let entries = GameDBLoader.loadDefaults()
        #expect(entries.count >= 130)

        let ids = entries.map(\.id)
        #expect(ids.count == Set(ids).count)

        let steamAppIds = entries.compactMap(\.steamAppId)
        #expect(steamAppIds.count == Set(steamAppIds).count)

        // Previously missing Steam App IDs now match directly through LaunchResolver.
        let backfilledSteamAppIds: [Int: String] = [
            870_780: "Control",
            435_150: "Divinity: Original Sin 2",
            1_659_040: "Hitman",
            20_920: "The Witcher 2",
            2_344_520: "Diablo IV",
            2_225_070: "Trackmania",
            11_020: "Trackmania Nations Forever",
            3_330: "Zuma Deluxe"
        ]
        for (appId, titleFragment) in backfilledSteamAppIds {
            let plan = LaunchResolver.plan(steamAppId: appId, entries: entries)
            #expect(plan.provenance.first?.contains(titleFragment) == true)
        }

        // Newly added DirectX 12 titles select D3DMetal and never DXVK.
        let newD3D12AppIds = [
            2_358_720, // Black Myth: Wukong
            2_215_430, // Ghost of Tsushima
            2_322_010, // God of War Ragnarok
            1_817_070, // Spider-Man Remastered
            1_888_930, // The Last of Us Part I
            1_623_730, // Palworld
            2_050_650, // Resident Evil 4
            2_124_490, // Silent Hill 2
            1_903_340, // Clair Obscur: Expedition 33
            1_643_320 // S.T.A.L.K.E.R. 2
        ]
        for appId in newD3D12AppIds {
            let plan = LaunchResolver.plan(steamAppId: appId, entries: entries)
            #expect(plan.overrides.graphicsBackend == .d3dMetal)
            #expect(plan.overrides.dxvk != true)
        }
    }

    @Test("LaunchResolver plans direct non-Steam executables and skips launchers")
    func launchResolverPlansDirectPrograms() throws {
        let entries = GameDBLoader.loadDefaults()

        let alanWakeURL = tempRoot.appending(path: "Games/Alan Wake 2/AlanWake2.exe")
        let awPlan = LaunchResolver.plan(programURL: alanWakeURL, entries: entries)
        #expect(awPlan.overrides.graphicsBackend == .d3dMetal)
        #expect(awPlan.overrides.avxEnabled == true)
        #expect(awPlan.overrides.metalFX == true)
        #expect(awPlan.overrides.fasterMode == true)
        #expect(awPlan.gameProfileEnvironment["D3DM_SUPPORT_DXR"] == "0")

        // User overrides win over GameDB defaults on direct program launches.
        var user = ProgramOverrides()
        user.fasterMode = false
        user.avxEnabled = false
        let overriddenPlan = LaunchResolver.plan(programURL: alanWakeURL, userOverrides: user, entries: entries)
        #expect(overriddenPlan.overrides.fasterMode == false)
        #expect(overriddenPlan.overrides.avxEnabled == false)
        #expect(overriddenPlan.overrides.graphicsBackend == .d3dMetal)

        // Launchers are never matched as games.
        let steamURL = tempRoot.appending(path: "Program Files (x86)/Steam/steam.exe")
        let steamPlan = LaunchResolver.plan(programURL: steamURL, entries: entries)
        #expect(steamPlan.overrides.isEmpty)
        #expect(steamPlan.provenance.isEmpty)
    }

    @Test("GraphicsAPIDetector selects DXMT for DirectX 10/11 when D3DMetal is absent")
    func graphicsAPIDetectorAutoBackend() {
        #expect(GraphicsAPIDetector.backend(for: .d3d12, d3dMetalAvailable: true, dxmtAvailable: true) == .d3dMetal)
        #expect(GraphicsAPIDetector.backend(for: .d3d12, d3dMetalAvailable: false, dxmtAvailable: true) == .wined3d)
        #expect(GraphicsAPIDetector.backend(for: .d3d11, d3dMetalAvailable: true, dxmtAvailable: true) == nil)
        #expect(GraphicsAPIDetector.backend(for: .d3d11, d3dMetalAvailable: false, dxmtAvailable: true) == .dxmt)
        #expect(GraphicsAPIDetector.backend(for: .d3d10, d3dMetalAvailable: false, dxmtAvailable: true) == .dxmt)
        #expect(GraphicsAPIDetector.backend(for: .d3d11, d3dMetalAvailable: false, dxmtAvailable: false) == nil)
        #expect(GraphicsAPIDetector.backend(for: .d3d9, d3dMetalAvailable: true, dxmtAvailable: true) == .wined3d)
        #expect(GraphicsAPIDetector.backend(for: .vulkan, d3dMetalAvailable: true, dxmtAvailable: true) == .wined3d)
        #expect(GraphicsAPIDetector.backend(for: .openGL, d3dMetalAvailable: true, dxmtAvailable: true) == .wined3d)
    }

    @Test("GameConfigApplicator applies, previews, and reverts MetalFX, Metal 4, Faster mode, and env vars")
    @MainActor
    func applicatorAppliesAndRevertsExtendedSettings() throws {
        let bottleURL = tempRoot.appending(path: "ApplicatorBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        try BottleSettings().encode(to: bottleURL.appending(path: "Metadata.plist"))
        let bottle = Bottle(bottleUrl: bottleURL)

        let variant = GameConfigVariant(
            id: "tuned", label: "Tuned", isDefault: true,
            settings: GameConfigVariantSettings(
                graphicsBackend: .d3dMetal, enhancedSync: .msync, avxEnabled: true,
                metalFX: false, metal4Enabled: false, fasterMode: true
            ),
            environmentVariables: ["D3DM_SUPPORT_DXR": "0"]
        )
        let entry = GameDBEntry(
            id: "test-tuned", title: "Test Tuned Game", steamAppId: 2_358_720,
            rating: .playable, variants: [variant]
        )

        let preview = GameConfigApplicator.previewChanges(
            variant: variant, bottle: bottle, steamAppId: entry.steamAppId
        )
        #expect(preview.contains { $0.settingName == "MetalFX Upscaling" && $0.newValue == "Disabled" })
        #expect(preview.contains { $0.settingName == "Metal 4 Backend" && $0.newValue == "Disabled" })
        #expect(preview.contains { $0.settingName == "Faster Mode (Half Resolution)" && $0.newValue == "Enabled" })
        #expect(preview.contains { $0.settingName == "D3DM_SUPPORT_DXR" && $0.newValue == "0" })

        let snapshot = try GameConfigApplicator.apply(entry: entry, variant: variant, to: bottle)
        #expect(bottle.settings.metalFX == false)
        #expect(bottle.settings.metal4Enabled == false)
        #expect(bottle.settings.avxEnabled == true)
        #expect(bottle.settings.fasterSteamApps.contains(2_358_720))
        #expect(bottle.settings.environmentVariables["D3DM_SUPPORT_DXR"] == "0")

        let env = Wine.constructWineEnvironment(for: bottle)
        #expect(env["D3DM_SUPPORT_DXR"] == "0")
        #expect(env["ROSETTA_ADVERTISE_AVX"] == "1")
        #expect(env["D3DM_ENABLE_METALFX"] == nil)
        #expect(env["D3DM_MTL4"] == nil)
        #expect(GameConfigApplicator.previewChanges(
            variant: variant, bottle: bottle, steamAppId: entry.steamAppId
        ).isEmpty)

        _ = try GameConfigApplicator.revert(bottle: bottle, snapshot: snapshot)
        #expect(bottle.settings.metalFX == true)
        #expect(bottle.settings.metal4Enabled == true)
        #expect(bottle.settings.avxEnabled == false)
        #expect(!bottle.settings.fasterSteamApps.contains(2_358_720))
        #expect(bottle.settings.environmentVariables.isEmpty)
    }

    @Test("WineEnvironment applies per-program AVX, MetalFX, DXMT spatial scaler, and launcher DXVK tuning")
    @MainActor
    func wineEnvironmentAppliesExtendedProgramAndLauncherFlags() throws {
        let bottleURL = tempRoot.appending(path: "EnvFlagsBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        // Per-program AVX and MetalFX overrides on D3DMetal.
        var d3dMetalOverrides = ProgramOverrides()
        d3dMetalOverrides.graphicsBackend = .d3dMetal
        d3dMetalOverrides.avxEnabled = true
        d3dMetalOverrides.metalFX = true
        let d3dEnv = Wine.constructWineEnvironment(for: bottle, programOverrides: d3dMetalOverrides)
        #expect(d3dEnv["ROSETTA_ADVERTISE_AVX"] == "1")
        #expect(d3dEnv["D3DM_ENABLE_METALFX"] == "1")
        #expect(d3dEnv["DXMT_LOG_LEVEL"] == "error")

        // Per-program Faster mode on DXMT enables DXMT MetalFX spatial swapchain and POSIX shader cache path.
        var dxmtOverrides = ProgramOverrides()
        dxmtOverrides.graphicsBackend = .dxmt
        dxmtOverrides.fasterMode = true
        let dxmtEnv = Wine.constructWineEnvironment(for: bottle, programOverrides: dxmtOverrides)
        #expect(dxmtEnv["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == "1")
        #expect(dxmtEnv["DXMT_SHADER_CACHE"] == "1")
        #expect(dxmtEnv["DXMT_SHADER_CACHE_PATH"]?.hasPrefix("/") == true)

        // Non-Steam Chromium launchers receive the managed DXVK config file with per-helper sections.
        bottle.settings.detectedLauncher = .epicGames
        let epicEnv = Wine.constructWineEnvironment(for: bottle)
        let confPath = try #require(epicEnv["DXVK_CONFIG_FILE"])
        #expect(confPath.hasPrefix("Z:"))
        let contents = try String(contentsOfFile: String(confPath.dropFirst(2)), encoding: .utf8)
        for section in [
            "[steamwebhelper.exe]",
            "[EpicWebHelper.exe]",
            "[SocialClubHelper.exe]",
            "[Battle.net Helper.exe]",
            "[EADesktop.exe]"
        ] {
            #expect(contents.contains(section))
        }
    }

    @Test("WineNativeResolution enables Faster dpiAwareness automatically for GameDB fasterMode titles")
    @MainActor
    func dpiAwarenessHonorsGameDBFasterModeAndSharpOverride() throws {
        let bottleURL = tempRoot.appending(path: "FasterModeBottle")
        let steamRoot = bottleURL.appending(path: "drive_c/Program Files (x86)/Steam")
        let steamApps = steamRoot.appending(path: "steamapps")
        let teardownDir = steamApps.appending(path: "common/Teardown")
        try FileManager.default.createDirectory(at: teardownDir, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: steamRoot.appending(path: "steam.exe"))
        try Data("MZ".utf8).write(to: teardownDir.appending(path: "teardown.exe"))
        let manifest = """
        "AppState"
        {
            "appid" "1167630"
            "name" "Teardown"
            "StateFlags" "4"
            "installdir" "Teardown"
        }
        """
        try manifest.write(to: steamApps.appending(path: "appmanifest_1167630.acf"), atomically: true, encoding: .utf8)

        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        let defaultAwareness = Dictionary(
            uniqueKeysWithValues: Wine.dpiAwareness(bottle: bottle).map { ($0.exe.lowercased(), $0.awareness) }
        )
        #expect(defaultAwareness["teardown.exe"] == 0)

        let sharpOverride = Dictionary(
            uniqueKeysWithValues: Wine.dpiAwareness(
                bottle: bottle,
                sharpExecutables: ["teardown.exe"]
            ).map { ($0.exe.lowercased(), $0.awareness) }
        )
        #expect(sharpOverride["teardown.exe"] == 2)
    }
}

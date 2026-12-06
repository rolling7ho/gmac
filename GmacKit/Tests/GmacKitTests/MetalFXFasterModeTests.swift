//
//  MetalFXFasterModeTests.swift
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

@Suite("MetalFX, DLSS nvngx staging, and Faster mode policy")
final class MetalFXFasterModeTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "gmac_metalfx_tests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    @Test("GPUDetection classifies Apple Silicon GPU tiers by name and core count")
    func gpuTierClassification() {
        #expect(GPUDetection.classifyGPUTier(gpuName: "Apple M1", gpuCoreCount: 8) == .base)
        #expect(GPUDetection.classifyGPUTier(gpuName: "Apple M3", gpuCoreCount: 10) == .base)
        #expect(GPUDetection.classifyGPUTier(gpuName: "Apple M2 Pro", gpuCoreCount: 16) == .pro)
        #expect(GPUDetection.classifyGPUTier(gpuName: "Apple M4 Max", gpuCoreCount: 40) == .maxOrUltra)
        #expect(GPUDetection.classifyGPUTier(gpuName: "Apple M2 Ultra", gpuCoreCount: 60) == .maxOrUltra)
        #expect(GPUDetection.classifyGPUTier(gpuName: nil, gpuCoreCount: 8) == .base)
        #expect(GPUDetection.classifyGPUTier(gpuName: nil, gpuCoreCount: 16) == .pro)
        #expect(GPUDetection.classifyGPUTier(gpuName: nil, gpuCoreCount: 32) == .maxOrUltra)
    }

    @Test("FasterModePolicy targets 67% internal scale on base GPUs and 75% on Pro/Max/Ultra")
    func fasterModePolicyScaleFactors() {
        let basePolicy = FasterModePolicy.resolve(
            gpuTier: .base,
            displayPixelCount: 2_560 * 1_600,
            backend: .dxmtD3D12,
            metalFXEnabled: true,
            explicitFasterMode: true
        )
        #expect(basePolicy.enabled == true)
        #expect(basePolicy.useDXMTSpatialSwapchain == true)
        #expect(basePolicy.enableDXMTNVExt == true)
        #expect(basePolicy.scaleFactorString == "1.50")
        #expect(basePolicy.sharpnessString == "0.50")

        let proPolicy = FasterModePolicy.resolve(
            gpuTier: .pro,
            displayPixelCount: 3_024 * 1_964,
            backend: .dxmt,
            metalFXEnabled: true,
            explicitFasterMode: true
        )
        #expect(proPolicy.useDXMTSpatialSwapchain == true)
        #expect(proPolicy.scaleFactorString == "1.333")

        let disabledMetalFX = FasterModePolicy.resolve(
            gpuTier: .base,
            backend: .dxmtD3D12,
            metalFXEnabled: false,
            explicitFasterMode: true
        )
        #expect(disabledMetalFX.useDXMTSpatialSwapchain == false)
        #expect(disabledMetalFX.enableDXMTNVExt == false)

        let d3dMetalPolicy = FasterModePolicy.resolve(
            gpuTier: .base,
            backend: .d3dMetal,
            metalFXEnabled: true,
            explicitFasterMode: true
        )
        #expect(d3dMetalPolicy.enabled == true)
        #expect(d3dMetalPolicy.useDXMTSpatialSwapchain == false)
        #expect(d3dMetalPolicy.enableDXMTNVExt == false)

        #expect(FasterModePolicy.recommendedForHost(gpuTier: .base, displayPixelCount: 2_560 * 1_600) == true)
        #expect(FasterModePolicy.recommendedForHost(gpuTier: .base, displayPixelCount: 1_920 * 1_080) == false)
        #expect(FasterModePolicy.recommendedForHost(gpuTier: .pro, displayPixelCount: 3_024 * 1_964) == false)
    }

    @Test("Wine.constructWineEnvironment sets DXMT spatial scale, sharpness, and NVEXT on DXMT and GmacD3D12")
    @MainActor
    func wineEnvironmentSetsDXMTMetalFXVariables() throws {
        let bottleURL = tempRoot.appending(path: "DXMTMetalFXBottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
        bottle.settings.metalFX = true

        var dxmtD3D12Overrides = ProgramOverrides()
        dxmtD3D12Overrides.graphicsBackend = .dxmtD3D12
        dxmtD3D12Overrides.fasterMode = true
        let d3d12Env = Wine.constructWineEnvironment(for: bottle, programOverrides: dxmtD3D12Overrides)

        #expect(d3d12Env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == "1")
        #expect(d3d12Env["DXMT_METALFX_SPATIAL_FACTOR"] == "1.50" || d3d12Env["DXMT_METALFX_SPATIAL_FACTOR"] == "1.333")
        #expect(d3d12Env["DXMT_METALFX_SHARPNESS"] == "0.50")
        #expect(d3d12Env["DXMT_ENABLE_NVEXT"] == "1")

        let overridesStr = d3d12Env["WINEDLLOVERRIDES"] ?? ""
        #expect(overridesStr.contains("nvngx=n,b"))
        #expect(overridesStr.contains("nvapi64=n,b"))

        // Launcher helper stripping still disables nvngx and nvapi64.
        let helperOverrides = Wine.disablingNVAPI(in: overridesStr)
        #expect(helperOverrides.contains("nvngx=;"))
        #expect(helperOverrides.contains("nvapi64=;"))
    }

    @Test("Wine.dpiAwareness keeps DXMT Faster games DPI-aware to avoid double-downscaling")
    @MainActor
    func dpiAwarenessPreventsDXMTDoubleDownscaling() throws {
        let bottleURL = tempRoot.appending(path: "DXMTNoDoubleScaleBottle")
        let steamRoot = bottleURL.appending(path: "drive_c/Program Files (x86)/Steam")
        let steamApps = steamRoot.appending(path: "steamapps")
        let gameDir = steamApps.appending(path: "common/DXMTGame")
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: steamRoot.appending(path: "steam.exe"))
        try Data("MZ".utf8).write(to: gameDir.appending(path: "dxmt_game.exe"))
        let manifest = """
        "AppState"
        {
            "appid" "888001"
            "name" "DXMTGame"
            "StateFlags" "4"
            "installdir" "DXMTGame"
        }
        """
        try manifest.write(to: steamApps.appending(path: "appmanifest_888001.acf"), atomically: true, encoding: .utf8)

        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
        bottle.settings.graphicsBackend = .dxmt
        bottle.settings.metalFX = true
        bottle.settings.fasterSteamApps = [888_001]

        let dxmtAwareness = Dictionary(
            uniqueKeysWithValues: Wine.dpiAwareness(bottle: bottle).map { ($0.exe.lowercased(), $0.awareness) }
        )
        #expect(dxmtAwareness["dxmt_game.exe"] == 2)

        // When MetalFX is off on DXMT, Wine falls back to 96 DPI Faster mode.
        bottle.settings.metalFX = false
        let fallbackAwareness = Dictionary(
            uniqueKeysWithValues: Wine.dpiAwareness(bottle: bottle).map { ($0.exe.lowercased(), $0.awareness) }
        )
        #expect(fallbackAwareness["dxmt_game.exe"] == 0)
    }

    private func makePE64Stub() -> Data {
        var pe64 = Data(count: 0x3C)
        pe64 += withUnsafeBytes(of: UInt32(0x40).littleEndian) { Data($0) }
        pe64 += Data("PE\0\0".utf8)
        pe64 += withUnsafeBytes(of: UInt16(0x8664).littleEndian) { Data($0) }
        return pe64 + Data(count: 16)
    }

    private func seedGmacD3D12Fixture(
        payloadRoot: URL, wineLibRoot: URL, prefixRoot: URL, gameDirs: [URL]
    ) throws {
        let fileManager = FileManager.default
        let dirs = [
            payloadRoot.appending(path: "x64"), payloadRoot.appending(path: "x32"),
            payloadRoot.appending(path: "unix"), wineLibRoot.appending(path: "x86_64-unix"),
            wineLibRoot.appending(path: "x86_64-windows"), wineLibRoot.appending(path: "i386-windows"),
            prefixRoot.appending(path: "drive_c/windows/system32"),
            prefixRoot.appending(path: "drive_c/windows/syswow64")
        ] + gameDirs
        for dir in dirs {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for arch in ["x64", "x32"] {
            for name in ["d3d12.dll", "dxgi.dll", "gmacmetal.dll"] {
                try Data("MZ \(arch)-\(name) gmacmetal.dll".utf8)
                    .write(to: payloadRoot.appending(path: arch).appending(path: name))
            }
        }
        try Data("MZ dxmt-nvngx".utf8).write(to: payloadRoot.appending(path: "x64/nvngx.dll"))
        try Data("MZ gmacmetal.dll nvapi64".utf8).write(to: payloadRoot.appending(path: "x64/nvapi64.dll"))
        try Data("so".utf8).write(to: payloadRoot.appending(path: "unix/gmacmetal.so"))
    }

    @Test("GmacD3D12 sync places and removes DXMT nvngx.dll and nvapi64.dll without overwriting vendor copies")
    func gmacD3D12SyncPlacesAndCleansNvidiaExtras() throws {
        let payloadRoot = tempRoot.appending(path: "Payload")
        let wineLibRoot = tempRoot.appending(path: "WineLib")
        let prefixRoot = tempRoot.appending(path: "Prefix")
        let gameDir = prefixRoot.appending(path: "drive_c/Games/DLSSGame")
        let otherDir = prefixRoot.appending(path: "drive_c/Games/OtherGame")
        try seedGmacD3D12Fixture(
            payloadRoot: payloadRoot, wineLibRoot: wineLibRoot,
            prefixRoot: prefixRoot, gameDirs: [gameDir, otherDir]
        )

        let gameExe = gameDir.appending(path: "game.exe")
        let otherExe = otherDir.appending(path: "other.exe")
        let pe64 = makePE64Stub()
        try pe64.write(to: gameExe)
        try pe64.write(to: otherExe)

        try Data("MZ dxmt-nvngx".utf8).write(to: otherDir.appending(path: "nvngx.dll"))
        let vendorNVAPI = Data("MZ vendor nvapi".utf8)
        try vendorNVAPI.write(to: otherDir.appending(path: "nvapi64.dll"))

        try GmacD3D12.sync(
            payloadRoot: payloadRoot, wineLibRoot: wineLibRoot, prefixRoot: prefixRoot,
            gameExecutables: [gameExe], otherExecutables: [otherExe]
        )

        let fileManager = FileManager.default
        #expect(fileManager.fileExists(atPath: gameDir.appending(path: "nvngx.dll").path(percentEncoded: false)))
        #expect(fileManager.fileExists(atPath: gameDir.appending(path: "nvapi64.dll").path(percentEncoded: false)))
        #expect(!fileManager.fileExists(atPath: otherDir.appending(path: "nvngx.dll").path(percentEncoded: false)))
        #expect(try Data(contentsOf: otherDir.appending(path: "nvapi64.dll")) == vendorNVAPI)
    }
}

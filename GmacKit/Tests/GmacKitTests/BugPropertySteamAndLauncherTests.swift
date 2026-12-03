//
//  BugPropertySteamAndLauncherTests.swift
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

@Suite("Bug Regression Properties: Steam and Launchers")
struct BugPropertySteamAndLauncherTests {
    @Test("SteamLauncher.clientArguments preserves caller args, injects GPU/sandbox flags, and gates fast flags")
    func steamClientArgumentsInvariants() {
        checkProperty(
            PropertyConfig("SteamLauncher.clientArguments invariants", seed: 0x5354_4D01),
            generate: { generateClientArgsCase(&$0) },
            verify: { sample in
                let url = URL(filePath: "/tmp/\(sample.exeName)")
                let actual = SteamLauncher.clientArguments(
                    for: url,
                    args: sample.args,
                    fastBootstrap: sample.fastBootstrap
                )
                try verifyClientArgs(actual: actual, sample: sample)
            }
        )
    }

    @Test("LauncherFixes.apply for Steam preserves every explicit non-recommended backend")
    @MainActor
    func steamLauncherFixesPreserveExplicitBackend() async {
        await checkPropertyAsync(
            PropertyConfig("LauncherFixes Steam backend preservation", seed: 0x4C46_5802, iterations: 48),
            generate: { generateSteamFixesCase(&$0) },
            verify: { sample in
                try verifySteamFixesPreservesBackend(sample)
            }
        )
    }

    @Test("Rockstar Steam titles trigger chain overrides, NVAPI/D3D12 disabling, and OpenGL renderer")
    @MainActor
    func rockstarPreInstallChainOverrides() async {
        await checkPropertyAsync(
            PropertyConfig("Rockstar pre-install chain overrides", seed: 0x5253_4B03, iterations: 24),
            generate: { generateRockstarSteamCase(&$0) },
            verify: { sample in
                try await verifyRockstarPreInstallOverrides(sample)
            }
        )
    }

    @Test("Direct steam.exe launch pins Steam helpers to DXVK and disables NVAPI across all bottle backends")
    @MainActor
    func steamDirectLaunchPinsHelpersToDXVK() async {
        await checkPropertyAsync(
            PropertyConfig("Steam direct launch pins helpers to DXVK", seed: 0x4458_5604, iterations: 12),
            generate: { PropGen.pick(from: GraphicsBackend.allCases, using: &$0) },
            verify: { backend in
                try await verifySteamDirectLaunchHelpers(backend: backend)
            }
        )
    }

    @Test("Per-game dpiAwareness assigns 0 for Faster, 2 for Sharp, and Option-as-Alt only for GTA V")
    @MainActor
    func perGameDPIAwarenessAndGTAOptionAsAlt() async {
        await checkPropertyAsync(
            PropertyConfig("Per-game dpiAwareness and GTA Option-as-Alt", seed: 0x4754_4105, iterations: 30),
            generate: { generateGameInputCase(&$0) },
            verify: { sample in
                try verifyGameInputAndDPI(sample)
            }
        )
    }

    @Test("SteamLauncher.ensureDownloadConfig writes defaults when absent and never mutates existing files")
    func steamDownloadConfigPreservation() {
        checkProperty(
            PropertyConfig("SteamLauncher.ensureDownloadConfig", seed: 0x444C_4306, iterations: 30),
            generate: { PropGen.asciiString(lengthRange: 4 ... 32, using: &$0) },
            verify: { customText in
                let root = FileManager.default.temporaryDirectory
                    .appending(path: "prop-dlcfg-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: root) }

                let cfgURL = root.appending(path: "steam_dev.cfg")
                SteamLauncher.ensureDownloadConfig(steamRoot: root)
                let created = try String(contentsOf: cfgURL, encoding: .utf8)
                try requireProperty(
                    created.contains("@nClientDownloadEnableHTTP2PlatformWindows 0"),
                    "Missing HTTP/2 flag"
                )
                try requireProperty(
                    created.contains("@cMaxInitialDownloadSources 15"),
                    "Missing initial sources flag"
                )

                try customText.write(to: cfgURL, atomically: true, encoding: .utf8)
                SteamLauncher.ensureDownloadConfig(steamRoot: root)
                let preserved = try String(contentsOf: cfgURL, encoding: .utf8)
                try requireProperty(preserved == customText, "ensureDownloadConfig overwrote existing steam_dev.cfg")
            }
        )
    }
}

private struct ClientArgsCase {
    let exeName: String
    let isSteam: Bool
    let args: [String]
    let fastBootstrap: Bool
}

private func generateClientArgsCase(_ rng: inout SeededRNG) -> ClientArgsCase {
    let isSteam = PropGen.bool(&rng)
    let exeName = isSteam ? PropGen.randomCase("steam.exe", using: &rng) : PropGen.executableName(using: &rng)
    var pool = [
        "-silent", "-shutdown", "-verifyfiles", "-forcesteamupdate", "-installupdate",
        "-CEF-FORCE-GPU", "-No-Cef-Sandbox", "-applaunch", "1174180"
    ]
    let count = PropGen.int(in: 0 ... 5, using: &rng)
    var args: [String] = []
    for _ in 0 ..< count {
        let idx = PropGen.int(in: 0 ... (pool.count - 1), using: &rng)
        args.append(pool.remove(at: idx))
    }
    return ClientArgsCase(exeName: exeName, isSteam: isSteam, args: args, fastBootstrap: PropGen.bool(&rng))
}

private func verifyClientArgs(actual: [String], sample: ClientArgsCase) throws {
    if !sample.isSteam || sample.args.contains("-shutdown") {
        try requireProperty(actual == sample.args, "Non-steam or shutdown modified args")
        return
    }
    try requireProperty(actual.suffix(sample.args.count).elementsEqual(sample.args), "Caller args suffix altered")
    let lower = actual.map { $0.lowercased() }
    try requireProperty(lower.filter { $0 == "-cef-force-gpu" }.count == 1, "Expected single -cef-force-gpu")
    let sandboxFlags = lower.filter { $0 == "-no-cef-sandbox" || $0 == "-cef-disable-sandbox" }
    try requireProperty(sandboxFlags.count == 1, "Expected single sandbox-disable flag")
    try requireProperty(!lower.contains("-nodircheck"), "Unexpected -nodircheck flag")

    let lowerInput = Set(sample.args.map { $0.lowercased() })
    let updateRequested = lowerInput.contains("-verifyfiles")
        || lowerInput.contains("-forcesteamupdate")
        || lowerInput.contains("-installupdate")
    let expectFast = sample.fastBootstrap && !updateRequested
    try requireProperty(lower.contains("-noverifyfiles") == expectFast, "Fast-bootstrap gating mismatch")
}

private struct SteamFixesCase {
    let bottleBackend: GraphicsBackend
    let recommendedBackend: GraphicsBackend
    let force: Bool
    let previouslySwitched: Bool
}

private func generateSteamFixesCase(_ rng: inout SeededRNG) -> SteamFixesCase {
    SteamFixesCase(
        bottleBackend: PropGen.pick(from: GraphicsBackend.allCases, using: &rng),
        recommendedBackend: PropGen.pick(from: [.d3dMetal, .dxmt, .dxvk], using: &rng),
        force: PropGen.bool(&rng),
        previouslySwitched: PropGen.bool(&rng)
    )
}

@MainActor
private func verifySteamFixesPreservesBackend(_ sample: SteamFixesCase) throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-fixes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: bottleDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bottleDir) }

    let bottle = Bottle(bottleUrl: bottleDir)
    bottle.settings.graphicsBackend = sample.bottleBackend
    bottle.settings.launcherSwitchedBackend = sample.previouslySwitched

    LauncherFixes.apply(
        to: bottle,
        launcher: .steam,
        force: sample.force,
        recommendedBackend: sample.recommendedBackend
    )

    if sample.bottleBackend != .recommended {
        try requireProperty(
            bottle.settings.graphicsBackend == sample.bottleBackend,
            "Explicit backend \(sample.bottleBackend) was overwritten to \(bottle.settings.graphicsBackend)"
        )
    } else if sample.recommendedBackend == .d3dMetal {
        try requireProperty(bottle.settings.graphicsBackend == .recommended, "Recommended shifted away on D3DMetal")
    } else {
        try requireProperty(bottle.settings.graphicsBackend == .dxvk, "Expected DXVK fallback without D3DMetal")
        try requireProperty(bottle.settings.launcherSwitchedBackend, "Expected launcherSwitchedBackend mark")
    }
}

private struct RockstarSteamCase {
    let hasRockstarTitle: Bool
    let rockstarAppID: Int
    let normalAppID: Int
}

private func generateRockstarSteamCase(_ rng: inout SeededRNG) -> RockstarSteamCase {
    let rsgIds = Array(LauncherType.rockstarSteamAppIds)
    return RockstarSteamCase(
        hasRockstarTitle: PropGen.bool(&rng),
        rockstarAppID: PropGen.pick(from: rsgIds, using: &rng),
        normalAppID: PropGen.int(in: 900_000 ... 999_000, using: &rng)
    )
}

@MainActor
private func verifyRockstarPreInstallOverrides(_ sample: RockstarSteamCase) async throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-rsg-\(UUID().uuidString)")
    let steamRoot = bottleDir.appending(path: "drive_c/Program Files (x86)/Steam")
    let steamApps = steamRoot.appending(path: "steamapps")
    try FileManager.default.createDirectory(at: steamApps, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bottleDir) }

    let steamExe = steamRoot.appending(path: "steam.exe")
    try Data("MZ".utf8).write(to: steamExe)
    try writeInstalledManifest(appId: sample.normalAppID, folder: "NormalGame", steamApps: steamApps)
    if sample.hasRockstarTitle {
        try writeInstalledManifest(appId: sample.rockstarAppID, folder: "RockstarGame", steamApps: steamApps)
    }

    let chain = Wine.chainExecutables(for: .steam, bottleURL: bottleDir)
    if sample.hasRockstarTitle {
        try requireProperty(chain == LauncherType.rockstar.chainExecutables, "Expected Rockstar chain executables")
    } else {
        try requireProperty(chain.isEmpty, "Unexpected Rockstar chain without Rockstar title")
    }

    let bottle = Bottle(bottleUrl: bottleDir)
    var env = Wine.constructWineEnvironment(for: bottle, recommendedBackend: .d3dMetal, builtinD3D12IsD3DMetal: true)
    var scopes: [(scope: Wine.DLLOverrideScope, overrides: String)] = []
    try await Wine.applyDLLOverrides(
        for: steamExe,
        bottle: bottle,
        wineEnvironment: &env,
        applyToDescendants: false,
        recommendedBackend: .d3dMetal,
        builtinD3D12IsD3DMetal: true
    ) { _, written in
        scopes = written
    }

    for exe in LauncherType.rockstar.chainExecutables {
        let entry = scopes.first { $0.scope == .program(exe) }
        if sample.hasRockstarTitle {
            let parsed = Wine.parseDLLOverrides(entry?.overrides ?? "")
            try requireProperty(parsed["nvapi"] == "" && parsed["nvapi64"] == "", "NVAPI not disabled on \(exe)")
            try requireProperty(parsed["d3d12"] == "", "d3d12 not disabled on \(exe)")
        } else {
            try requireProperty(entry == nil, "Unexpected chain entry \(exe) without Rockstar title")
        }
    }
    for exe in LauncherType.rockstar.openGLRendererExecutables {
        let d3d = scopes.first { $0.scope == .programDirect3D(exe) }
        try requireProperty((d3d?.overrides == "renderer=gl") == sample.hasRockstarTitle, "OpenGL renderer mismatch")
    }
}

private func writeInstalledManifest(appId: Int, folder: String, steamApps: URL) throws {
    let installDir = steamApps.appending(path: "common/\(folder)")
    try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
    try Data("MZ".utf8).write(to: installDir.appending(path: "game_\(appId).exe"))
    let acf = """
    "AppState"
    {
        "appid" "\(appId)"
        "name" "Game \(appId)"
        "StateFlags" "4"
        "installdir" "\(folder)"
    }
    """
    try acf.write(to: steamApps.appending(path: "appmanifest_\(appId).acf"), atomically: true, encoding: .utf8)
}

@MainActor
private func verifySteamDirectLaunchHelpers(backend: GraphicsBackend) async throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-steamhlp-\(UUID().uuidString)")
    let steamExe = bottleDir.appending(path: "drive_c/Program Files (x86)/Steam/steam.exe")
    try FileManager.default.createDirectory(at: steamExe.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("MZ".utf8).write(to: steamExe)
    defer { try? FileManager.default.removeItem(at: bottleDir) }

    let bottle = Bottle(bottleUrl: bottleDir)
    bottle.settings.graphicsBackend = backend
    var env = Wine.constructWineEnvironment(for: bottle, recommendedBackend: .d3dMetal, builtinD3D12IsD3DMetal: true)
    var scopes: [(scope: Wine.DLLOverrideScope, overrides: String)] = []
    try await Wine.applyDLLOverrides(
        for: steamExe,
        bottle: bottle,
        wineEnvironment: &env,
        applyToDescendants: false,
        recommendedBackend: .d3dMetal,
        builtinD3D12IsD3DMetal: true
    ) { _, written in
        scopes = written
    }

    try requireProperty(env["WINEDLLOVERRIDES"] == nil, "WINEDLLOVERRIDES remained in environment")
    for helper in LauncherType.steam.helperExecutables {
        let entry = try #require(scopes.first { $0.scope == .program(helper) })
        let parsed = Wine.parseDLLOverrides(entry.overrides)
        try requireProperty(parsed["d3d11"] == "n,b", "Helper \(helper) missing DXVK d3d11=n,b")
        try requireProperty(parsed["nvapi64"] == "" && parsed["nvapi"] == "", "Helper \(helper) missing NVAPI disable")
    }
}

private struct GameInputCase {
    let fasterAppID: Int
    let sharpAppID: Int
    let gtaExeName: String
    let otherExeName: String
}

private func generateGameInputCase(_ rng: inout SeededRNG) -> GameInputCase {
    let gtaBase = PropGen.bool(&rng) ? "gta5.exe" : "gta5_enhanced.exe"
    return GameInputCase(
        fasterAppID: 800_100 + PropGen.int(in: 1 ... 99, using: &rng),
        sharpAppID: 800_200 + PropGen.int(in: 1 ... 99, using: &rng),
        gtaExeName: PropGen.randomCase(gtaBase, using: &rng),
        otherExeName: PropGen.executableName(using: &rng)
    )
}

@MainActor
private func verifyGameInputAndDPI(_ sample: GameInputCase) throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-gta-\(UUID().uuidString)")
    let steamRoot = bottleDir.appending(path: "drive_c/Program Files (x86)/Steam")
    let steamApps = steamRoot.appending(path: "steamapps")
    try FileManager.default.createDirectory(at: steamApps, withIntermediateDirectories: true)
    try Data("MZ".utf8).write(to: steamRoot.appending(path: "steam.exe"))
    defer { try? FileManager.default.removeItem(at: bottleDir) }

    let fasterDir = steamApps.appending(path: "common/FasterGame")
    let sharpDir = steamApps.appending(path: "common/SharpGame")
    try FileManager.default.createDirectory(at: fasterDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: sharpDir, withIntermediateDirectories: true)
    try Data("MZ".utf8).write(to: fasterDir.appending(path: "faster.exe"))
    try Data("MZ".utf8).write(to: sharpDir.appending(path: "sharp.exe"))
    try writeCustomManifest(appId: sample.fasterAppID, folder: "FasterGame", steamApps: steamApps)
    try writeCustomManifest(appId: sample.sharpAppID, folder: "SharpGame", steamApps: steamApps)

    let bottle = Bottle(bottleUrl: bottleDir)
    bottle.settings.fasterSteamApps = [sample.fasterAppID]

    let inputList = [sample.gtaExeName, sample.otherExeName, "steam.exe", "bad\\name.exe"]
    let filtered = Wine.dpiAwareExecutables(bottle: bottle, gameExecutables: inputList)
    try requireProperty(!filtered.contains("steam.exe"), "Included steam.exe")
    try requireProperty(!filtered.contains("bad\\name.exe"), "Included backslash executable")

    let awareness = Dictionary(
        uniqueKeysWithValues: Wine.dpiAwareness(bottle: bottle, gameExecutables: inputList)
            .map { ($0.exe.lowercased(), $0.awareness) }
    )
    try requireProperty(awareness["faster.exe"] == 0, "Faster game should have dpiAwareness 0")
    try requireProperty(awareness["sharp.exe"] == 2, "Sharp game should have dpiAwareness 2")

    let inputDoc = WineGameInput.document(bottle: bottle, resolvedExecutables: [sample.gtaExeName, sample.otherExeName])
    try requireProperty(inputDoc.contains("AppDefaults\\\(sample.gtaExeName)\\Mac Driver"), "Missing GTA section")
    try requireProperty(inputDoc.contains(#""LeftOptionIsAlt"="y""#), "Missing GTA LeftOptionIsAlt")
    let otherSection = inputDoc.components(separatedBy: sample.otherExeName)
    if otherSection.count > 1 {
        let trailing = otherSection[1].components(separatedBy: "\n\n").first ?? ""
        try requireProperty(!trailing.contains("LeftOptionIsAlt"), "Non-GTA executable received LeftOptionIsAlt")
    }
}

private func writeCustomManifest(appId: Int, folder: String, steamApps: URL) throws {
    let acf = """
    "AppState"
    {
        "appid" "\(appId)"
        "name" "Game \(appId)"
        "StateFlags" "4"
        "installdir" "\(folder)"
    }
    """
    try acf.write(to: steamApps.appending(path: "appmanifest_\(appId).acf"), atomically: true, encoding: .utf8)
}

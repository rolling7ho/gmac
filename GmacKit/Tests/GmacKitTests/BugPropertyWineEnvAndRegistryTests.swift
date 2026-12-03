//
//  BugPropertyWineEnvAndRegistryTests.swift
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

@Suite("Bug Regression Properties: Wine Environment and Registry")
struct BugPropertyWineEnvAndRegistryTests {
    @Test("Wine.syncEnvironment and Wine.prewarmEnvironment preserve sync primitives across bottle configs")
    @MainActor
    func syncAndPrewarmEnvironmentPreservation() async {
        await checkPropertyAsync(
            PropertyConfig("Wine sync and prewarm environment", seed: 0x4D53_5901, iterations: 40),
            generate: { generateBottleConfigCase(&$0) },
            verify: { sample in
                let bottleURL = FileManager.default.temporaryDirectory
                    .appending(path: "prop-sync-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: bottleURL) }

                let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)
                bottle.settings.enhancedSync = sample.sync
                bottle.settings.graphicsBackend = sample.backend
                bottle.settings.metalHud = sample.metalHud
                bottle.settings.shaderCacheEnabled = sample.shaderCache

                let full = Wine.constructWineEnvironment(for: bottle)
                let expectedSync = full.filter { Wine.syncEnvironmentKeys.contains($0.key) }
                try requireProperty(Wine.syncEnvironment(for: bottle) == expectedSync, "syncEnvironment diverged")

                let prewarm = Wine.prewarmEnvironment(for: bottle)
                try requireProperty(prewarm["WINEPREFIX"] == full["WINEPREFIX"], "prewarm WINEPREFIX diverged")
                try requireProperty(prewarm["WINEDEBUG"] == "-all", "prewarm WINEDEBUG was not -all")
                for key in Wine.syncEnvironmentKeys {
                    try requireProperty(prewarm[key] == full[key], "prewarm key \(key) diverged")
                }
            }
        )
    }

    @Test("DLLOverrideResolver compares custom overrides against the winning managed mode")
    func dllOverrideResolverWinningMode() {
        checkProperty(
            PropertyConfig("DLLOverrideResolver effective managed mode", seed: 0x444C_4C02),
            generate: { generateOverrideResolverCase(&$0) },
            verify: { sample in
                let resolver = DLLOverrideResolver(
                    managed: sample.managed,
                    bottleCustom: sample.bottleCustom,
                    programCustom: sample.programCustom
                )
                let warnedDLLs = Set(resolver.resolve().warnings.map(\.dllName))
                let expectedConflicts = expectedOverrideConflicts(for: sample)
                try requireProperty(
                    warnedDLLs == expectedConflicts,
                    "Conflict mismatch: got \(warnedDLLs), expected \(expectedConflicts)"
                )
            }
        )
    }

    @Test("Wine registryDocument filters non-renderable overrides and disables NVAPI/D3D12 idempotently")
    func dllOverrideDocumentAndDisableHelpers() {
        checkProperty(
            PropertyConfig("Wine registryDocument and disable helpers", seed: 0x5245_4703),
            generate: { generateRegistryRenderCase(&$0) },
            verify: { sample in
                let doc = Wine.registryDocument(for: [(key: sample.key, overrides: sample.overrides)])
                try verifyRenderedRegistryDocument(doc, sample: sample)

                let baseStr = sample.validPairs.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
                let noNVAPI = Wine.disablingNVAPI(in: baseStr)
                try requireProperty(noNVAPI == Wine.disablingNVAPI(in: noNVAPI), "disablingNVAPI is not idempotent")
                let parsedNVAPI = Wine.parseDLLOverrides(noNVAPI)
                for dll in ["nvapi", "nvapi64", "nvngx"] {
                    try requireProperty(parsedNVAPI[dll] == "", "Missing disabled \(dll)")
                }

                let noD3D12 = Wine.disablingD3D12(in: baseStr)
                try requireProperty(noD3D12 == Wine.disablingD3D12(in: noD3D12), "disablingD3D12 is not idempotent")
                try requireProperty(Wine.parseDLLOverrides(noD3D12)["d3d12"] == "", "Missing disabled d3d12")
            }
        )
    }

    @Test("Wine launchArguments strips commas and spaces from desktop names and generateRunCommand sorts keys")
    func virtualDesktopAndDeterministicCommand() {
        checkProperty(
            PropertyConfig("Virtual desktop sanitization and sorted command", seed: 0x4453_4B04),
            generate: { generateDesktopAndEnvCase(&$0) },
            verify: { sample in
                var overrides = ProgramOverrides()
                overrides.virtualDesktopEnabled = true
                overrides.resolutionPreset = sample.preset
                let exe = URL(filePath: "/tmp/\(sample.rawExeName)")
                let args = Wine.launchArguments(for: exe, args: [], programOverrides: overrides)
                let desktopArg = try #require(args.first { $0.hasPrefix("/desktop=") })
                let parts = String(desktopArg.dropFirst("/desktop=".count))
                    .split(separator: ",", omittingEmptySubsequences: false)
                try requireProperty(parts.count == 2, "Desktop argument had unexpected commas: \(desktopArg)")
                try requireProperty(!parts[0].contains(" "), "Desktop name still contained spaces: \(desktopArg)")

                let launch = Wine.PreparedLaunch(environment: sample.env, arguments: ["start", "/unix", exe.path()])
                let cmdA = Wine.generateRunCommand(for: launch, wineBinary: URL(filePath: "/usr/bin/wine64"))
                let cmdB = Wine.generateRunCommand(for: launch, wineBinary: URL(filePath: "/usr/bin/wine64"))
                try requireProperty(cmdA == cmdB, "generateRunCommand was non-deterministic")
                let sortedPrefix = sample.env.keys.sorted()
                    .map { "\($0)=\(sample.env[$0] ?? "")" }.joined(separator: " ")
                try requireProperty(cmdA.hasPrefix(sortedPrefix), "Command prefix not sorted: \(cmdA)")
            }
        )
    }

    @Test("steamAutostartRemoval matches Run Steam entries case-insensitively")
    @MainActor
    func steamAutostartCaseInsensitive() async {
        await checkPropertyAsync(
            PropertyConfig("steamAutostartRemoval case-insensitive", seed: 0x5255_4E05, iterations: 40),
            generate: { generateSteamRunRegCase(&$0) },
            verify: { sample in
                let bottleDir = FileManager.default.temporaryDirectory
                    .appending(path: "prop-runreg-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: bottleDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: bottleDir) }
                try sample.userReg.write(
                    to: bottleDir.appending(path: "user.reg"), atomically: true, encoding: .utf8
                )
                let removal = Wine.steamAutostartRemoval(bottle: Bottle(bottleUrl: bottleDir))
                if sample.hasSteamEntry {
                    try requireProperty(removal.contains(#""Steam"=-"#), "Missed Steam autostart removal")
                } else {
                    try requireProperty(removal.isEmpty, "Unexpected removal for bottle without Steam Run entry")
                }
            }
        )
    }

    @Test("commandActsAsControl defaults to true and commandKeyDocument emits minimal registry changes")
    @MainActor
    func commandKeyDocumentMinimalSync() async {
        #expect(BottleSettings().commandActsAsControl == true)
        await checkPropertyAsync(
            PropertyConfig("Wine.commandKeyDocument minimal sync", seed: 0x434D_4406, iterations: 40),
            generate: { generateCommandKeyCase(&$0) },
            verify: { try verifyCommandKeyCase($0) }
        )
    }

    @Test("Steam GPU recovery, smooth-scroll default, and video-decode default trigger on exact registry states")
    @MainActor
    func steamRegistryDefaultsAndRecovery() async {
        await checkPropertyAsync(
            PropertyConfig("Steam GPU, scroll, and video registry defaults", seed: 0x4750_5507, iterations: 40),
            generate: { generateSteamRegDefaultsCase(&$0) },
            verify: { try verifySteamRegDefaultsCase($0) }
        )
    }
}

private struct BottleConfigCase {
    let sync: EnhancedSync
    let backend: GraphicsBackend
    let metalHud: Bool
    let shaderCache: Bool
}

private func generateBottleConfigCase(_ rng: inout SeededRNG) -> BottleConfigCase {
    BottleConfigCase(
        sync: PropGen.pick(from: [.none, .esync, .msync], using: &rng),
        backend: PropGen.pick(from: GraphicsBackend.allCases, using: &rng),
        metalHud: PropGen.bool(&rng),
        shaderCache: PropGen.bool(&rng)
    )
}

private struct OverrideResolverCase {
    let managed: [(entry: DLLOverrideEntry, source: DLLOverrideSource)]
    let bottleCustom: [DLLOverrideEntry]
    let programCustom: [DLLOverrideEntry]
}

private func generateOverrideResolverCase(_ rng: inout SeededRNG) -> OverrideResolverCase {
    let dllPool = ["d3d11", "dxgi", "d3d12", "nvapi64"]
    let modes = DLLOverrideMode.allCases
    let managedCount = PropGen.int(in: 2 ... 6, using: &rng)
    let managed: [(entry: DLLOverrideEntry, source: DLLOverrideSource)] = (0 ..< managedCount).map { _ in
        let dll = PropGen.pick(from: dllPool, using: &rng)
        let mode = PropGen.pick(from: modes, using: &rng)
        return (DLLOverrideEntry(dllName: dll, mode: mode), PropGen.bool(&rng) ? .dxvk : .launcher("Steam"))
    }
    let bottleCustom = (0 ..< PropGen.int(in: 0 ... 2, using: &rng)).map { _ in
        let dll = PropGen.pick(from: dllPool, using: &rng)
        return DLLOverrideEntry(dllName: dll, mode: PropGen.pick(from: modes, using: &rng))
    }
    let programCustom = (0 ..< PropGen.int(in: 0 ... 2, using: &rng)).map { _ in
        let dll = PropGen.pick(from: dllPool, using: &rng)
        return DLLOverrideEntry(dllName: dll, mode: PropGen.pick(from: modes, using: &rng))
    }
    return OverrideResolverCase(managed: managed, bottleCustom: bottleCustom, programCustom: programCustom)
}

private func expectedOverrideConflicts(for sample: OverrideResolverCase) -> Set<String> {
    var winningManaged: [String: DLLOverrideMode] = [:]
    var effective: [String: DLLOverrideMode] = [:]
    for (entry, _) in sample.managed {
        winningManaged[entry.dllName] = entry.mode
        effective[entry.dllName] = entry.mode
    }
    for entry in sample.bottleCustom {
        effective[entry.dllName] = entry.mode
    }
    for entry in sample.programCustom {
        effective[entry.dllName] = entry.mode
    }
    var conflicts: Set<String> = []
    for (dll, mode) in winningManaged where effective[dll] != mode {
        conflicts.insert(dll)
    }
    return conflicts
}

private struct RegistryRenderCase {
    let key: String
    let overrides: [String: String]
    let validPairs: [(String, String)]
    let invalidKeys: [String]
}

private func generateRegistryRenderCase(_ rng: inout SeededRNG) -> RegistryRenderCase {
    let key = #"HKCU\Software\Wine\DllOverrides"#
    var overrides: [String: String] = [:]
    var validPairs: [(String, String)] = []
    var invalidKeys: [String] = []
    let validNames = ["d3d11", "dxgi", "msvcp140", "nvapi64"]
    let validModes = ["n,b", "b", "n", ""]
    for idx in 0 ..< PropGen.int(in: 1 ... 3, using: &rng) {
        let dll = "\(validNames[idx])_\(idx)"
        let mode = PropGen.pick(from: validModes, using: &rng)
        overrides[dll] = mode
        validPairs.append((dll, mode))
    }
    let badKey = PropGen.pick(from: ["bad\"dll", "bad\\dll", "bad dll"], using: &rng)
    overrides[badKey] = "n,b"
    invalidKeys.append(badKey)
    if PropGen.bool(&rng) {
        overrides["goodname"] = "n\"evil"
        invalidKeys.append("goodname")
    }
    return RegistryRenderCase(key: key, overrides: overrides, validPairs: validPairs, invalidKeys: invalidKeys)
}

private func verifyRenderedRegistryDocument(_ doc: String, sample: RegistryRenderCase) throws {
    try requireProperty(doc.contains("[-\(sample.key)]"), "Missing key deletion header")
    for badKey in sample.invalidKeys {
        try requireProperty(!doc.contains("\"\(badKey)\""), "Unsafe entry \(badKey) was rendered")
    }
    for (dll, mode) in sample.validPairs {
        try requireProperty(doc.contains("\"\(dll)\"=\"\(mode)\""), "Valid entry \(dll)=\(mode) missing")
    }
}

private struct DesktopAndEnvCase {
    let rawExeName: String
    let preset: ResolutionPreset
    let env: [String: String]
}

private func generateDesktopAndEnvCase(_ rng: inout SeededRNG) -> DesktopAndEnvCase {
    let stemA = PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 2 ... 5, using: &rng)
    let stemB = PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 2 ... 5, using: &rng)
    var env: [String: String] = [:]
    for _ in 0 ..< PropGen.int(in: 2 ... 5, using: &rng) {
        env[PropGen.safeIdentifier(lengthRange: 3 ... 8, using: &rng)] =
            PropGen.asciiString(lengthRange: 1 ... 6, using: &rng)
    }
    return DesktopAndEnvCase(
        rawExeName: "\(stemA), \(stemB), App.exe",
        preset: PropGen.pick(from: ResolutionPreset.allCases, using: &rng),
        env: env
    )
}

private struct SteamRunRegCase {
    let userReg: String
    let hasSteamEntry: Bool
}

private func generateSteamRunRegCase(_ rng: inout SeededRNG) -> SteamRunRegCase {
    let hasSteam = PropGen.bool(&rng)
    let decoyName = PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 3 ... 7, using: &rng)
    var lines = [
        "WINE REGISTRY Version 2",
        "",
        #"[Software\\Microsoft\\Windows\\CurrentVersion\\Run] 1700000000"#,
        "\"\(decoyName)\"=\"C:\\\\Apps\\\\tool.exe\""
    ]
    if hasSteam {
        let steamKey = PropGen.randomCase("Steam", using: &rng)
        lines.append("\"\(steamKey)\"=\"C:\\\\Program Files (x86)\\\\Steam\\\\steam.exe\"")
    }
    return SteamRunRegCase(userReg: lines.joined(separator: "\n") + "\n", hasSteamEntry: hasSteam)
}

private struct CommandKeyCase {
    let actsAsCtrl: Bool
    let leftValue: String?
    let rightValue: String?
}

private func generateCommandKeyCase(_ rng: inout SeededRNG) -> CommandKeyCase {
    let options: [String?] = [nil, "y", "Y", "n", "N"]
    return CommandKeyCase(
        actsAsCtrl: PropGen.bool(&rng),
        leftValue: PropGen.pick(from: options, using: &rng),
        rightValue: PropGen.pick(from: options, using: &rng)
    )
}

@MainActor
private func verifyCommandKeyCase(_ sample: CommandKeyCase) throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-cmdkey-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: bottleDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bottleDir) }
    var lines = ["WINE REGISTRY Version 2", "", #"[Software\\Wine\\Mac Driver] 1700000000"#]
    if let left = sample.leftValue { lines.append("\"LeftCommandIsCtrl\"=\"\(left)\"") }
    if let right = sample.rightValue { lines.append("\"RightCommandIsCtrl\"=\"\(right)\"") }
    try (lines.joined(separator: "\n") + "\n")
        .write(to: bottleDir.appending(path: "user.reg"), atomically: true, encoding: .utf8)

    let bottle = Bottle(bottleUrl: bottleDir)
    bottle.settings.commandActsAsControl = sample.actsAsCtrl
    let doc = Wine.commandKeyDocument(bottle: bottle)
    let expected = sample.actsAsCtrl ? "Y" : "N"
    let leftNeedsWrite = (sample.leftValue?.uppercased().first.map(String.init) ?? "N") != expected
    let rightNeedsWrite = (sample.rightValue?.uppercased().first.map(String.init) ?? "N") != expected
    try requireProperty(doc.contains("\"LeftCommandIsCtrl\"=\"\(expected)\"") == leftNeedsWrite, "Left mismatch")
    try requireProperty(doc.contains("\"RightCommandIsCtrl\"=\"\(expected)\"") == rightNeedsWrite, "Right mismatch")
}

private struct SteamRegDefaultsCase {
    let gpuAccel: String?
    let smoothScroll: String?
    let h264Accel: String?
}

private func generateSteamRegDefaultsCase(_ rng: inout SeededRNG) -> SteamRegDefaultsCase {
    let choices: [String?] = [nil, "dword:00000000", "dword:00000001", "dword:0000000a"]
    return SteamRegDefaultsCase(
        gpuAccel: PropGen.pick(from: choices, using: &rng),
        smoothScroll: PropGen.pick(from: choices, using: &rng),
        h264Accel: PropGen.pick(from: choices, using: &rng)
    )
}

@MainActor
private func verifySteamRegDefaultsCase(_ sample: SteamRegDefaultsCase) throws {
    let bottleDir = FileManager.default.temporaryDirectory.appending(path: "prop-steamreg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: bottleDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bottleDir) }
    var lines = ["WINE REGISTRY Version 2", "", #"[Software\\Valve\\Steam] 1700000000"#]
    if let val = sample.gpuAccel { lines.append("\"GPUAccelWebViewsV3\"=\(val)") }
    if let val = sample.smoothScroll { lines.append("\"SmoothScrollWebViews\"=\(val)") }
    if let val = sample.h264Accel { lines.append("\"H264HWAccel\"=\(val)") }
    try (lines.joined(separator: "\n") + "\n")
        .write(to: bottleDir.appending(path: "user.reg"), atomically: true, encoding: .utf8)

    let bottle = Bottle(bottleUrl: bottleDir)
    let gpuDoc = Wine.steamGPURecovery(bottle: bottle)
    let expectGPURecovery = sample.gpuAccel?.lowercased() == "dword:00000000"
    try requireProperty(gpuDoc.contains("dword:00000001") == expectGPURecovery, "GPU recovery mismatch")
    let scrollDoc = Wine.steamSmoothScrollDefault(bottle: bottle)
    try requireProperty(scrollDoc.contains("dword:00000000") == (sample.smoothScroll == nil), "Scroll default mismatch")
    let videoDoc = Wine.steamVideoDecodeDefault(bottle: bottle)
    try requireProperty(videoDoc.contains("dword:00000000") == (sample.h264Accel == nil), "Video default mismatch")
}

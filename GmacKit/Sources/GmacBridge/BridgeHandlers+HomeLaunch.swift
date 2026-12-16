//
//  BridgeHandlers+HomeLaunch.swift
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

import AppKit
import CoreGraphics
import Foundation
import GmacKit

extension BridgeRouter {
    static func homeLaunchKey(launchKind: String, params: [String: JSONValue]) throws -> String {
        switch launchKind {
        case "steam":
            guard let appID = params["steamAppId"]?.intValue else {
                throw BridgeError.invalidParams("Missing Steam app ID.")
            }
            return "steam:\(appID)"
        case "program":
            guard let programPath = params["programPath"]?.stringValue, !programPath.isEmpty else {
                throw BridgeError.invalidParams("Missing executable path.")
            }
            return "program:\(programPath)"
        default:
            throw BridgeError.invalidParams("Unsupported launch kind: \(launchKind)")
        }
    }

    @MainActor
    func dispatchHomeLaunch(
        requestID: Int,
        launchKind: String,
        params: [String: JSONValue],
        bottle: Bottle
    ) async throws -> JSONValue {
        switch launchKind {
        case "steam":
            try await launchSteamHomeItem(requestID: requestID, params: params, bottle: bottle)
        case "program":
            try await launchProgramHomeItem(requestID: requestID, params: params, bottle: bottle)
        default:
            throw BridgeError.invalidParams("Unsupported launch kind: \(launchKind)")
        }
    }

    @MainActor
    func launchSteamHomeItem(requestID: Int, params: [String: JSONValue], bottle: Bottle) async throws -> JSONValue {
        guard let appID = params["steamAppId"]?.intValue else {
            throw BridgeError.invalidParams("Missing Steam app ID.")
        }
        emitLaunchProgress(requestID: requestID, stage: "preparing", message: "Preparing game launch...")
        let steamGame = SteamLibrary.enumerate(bottleURL: bottle.url).first { $0.appId == appID }
        let primaryExe = steamGame.flatMap { SteamLibrary.executableURLs(under: $0.installURL).first }
        let savedSettings = primaryExe.flatMap { Program.persistedSettings(for: $0, bottleURL: bottle.url) }
        var extraEnv = savedSettings?.environment ?? [:]
        if let locale = savedSettings?.locale, locale != .auto {
            extraEnv["LC_ALL"] = locale.rawValue
        }

        let bottleKey = Self.canonicalBottlePath(bottle.url)
        SteamLaunchTracker.shared.markLaunching(bottlePath: bottleKey, duration: 180)
        defer { SteamLaunchTracker.shared.clearLaunching(bottlePath: bottleKey) }

        let steamHostPIDs = await SteamLauncher.hostSteamProcessIDs().steam
        let steamAlreadyUp = await SteamLauncher.isClientRunning(bottle: bottle, hostSteamPIDs: steamHostPIDs)
        emitLaunchProgress(
            requestID: requestID,
            stage: steamAlreadyUp ? "launching_game" : "starting_steam",
            message: steamAlreadyUp ? "Launching game via Steam..." : "Starting Steam engine for game launch..."
        )
        try await awaitSteamGameSpawn(SteamGameSpawnRequest(
            requestID: requestID,
            appID: appID,
            bottle: bottle,
            installURL: steamGame?.installURL,
            steamAlreadyUp: steamAlreadyUp,
            extraArgs: savedSettings?.arguments.split(separator: " ").map(String.init) ?? [],
            extraEnv: extraEnv
        ))
        return .object(["launched": .bool(true)])
    }

    private struct SteamGameSpawnRequest {
        let requestID: Int
        let appID: Int
        let bottle: Bottle
        let installURL: URL?
        let steamAlreadyUp: Bool
        let extraArgs: [String]
        let extraEnv: [String: String]
    }

    @MainActor
    private func awaitSteamGameSpawn(_ spawn: SteamGameSpawnRequest) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let gate = LaunchSpawnGate(continuation)
            do {
                let launchTask = try SteamLauncher.launch(
                    appId: spawn.appID,
                    bottle: spawn.bottle,
                    installURL: spawn.installURL,
                    clientIsRunning: spawn.steamAlreadyUp,
                    additionalArgs: spawn.extraArgs,
                    additionalEnvironment: spawn.extraEnv,
                    onOutput: { output in
                        if case .started = output {
                            gate.resume(.success(()))
                        }
                    },
                    onStage: { stage, message in
                        self.emitLaunchProgress(requestID: spawn.requestID, stage: stage, message: message)
                    }
                )
                Task { @MainActor in
                    do {
                        _ = try await launchTask.value
                        gate.resume(.success(()))
                    } catch {
                        gate.resume(.failure(error))
                    }
                }
            } catch {
                gate.resume(.failure(error))
            }
        }
    }

    @MainActor
    func launchProgramHomeItem(requestID: Int, params: [String: JSONValue], bottle: Bottle) async throws -> JSONValue {
        guard let programPath = params["programPath"]?.stringValue, !programPath.isEmpty else {
            throw BridgeError.invalidParams("Missing executable path.")
        }
        let programURL = URL(filePath: programPath)
        guard FileManager.default.fileExists(atPath: programURL.path(percentEncoded: false)) else {
            throw BridgeError.operationFailed("Executable does not exist on disk.")
        }

        emitLaunchProgress(requestID: requestID, stage: "preparing", message: "Preparing Windows environment...")
        LauncherFixes.detectAndApply(from: programURL, for: bottle)
        let program = Program(url: programURL, bottle: bottle)
        let args = program.settings.arguments.split(separator: " ").map(String.init)

        if LauncherType.detect(from: programURL) == .steam {
            return try await launchSteamProgramItem(
                requestID: requestID, program: program, args: args, bottle: bottle
            )
        }

        let wineActive = HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) == true
        emitLaunchProgress(
            requestID: requestID,
            stage: wineActive ? "starting_app" : "starting_wine",
            message: wineActive ? "Starting \(program.name)..." : "Starting Wine engine and \(program.name)..."
        )
        try await startProgramUntilSpawned(program: program, args: args, bottle: bottle)
        return .object(["launched": .bool(true)])
    }

    @MainActor
    private func launchSteamProgramItem(
        requestID: Int,
        program: Program,
        args: [String],
        bottle: Bottle
    ) async throws -> JSONValue {
        let bottleKey = Self.canonicalBottlePath(bottle.url)
        let hostProcesses = await SteamLauncher.hostSteamProcessIDs()
        let hostPIDs = hostProcesses.steam
        if await SteamLauncher.isClientRunning(bottle: bottle, hostSteamPIDs: hostPIDs) {
            SteamLaunchTracker.shared.clearLaunching(bottlePath: bottleKey)
            let knownPIDs = hostPIDs.union(hostProcesses.webHelper)
            activateRunningSteamWindows(steamPIDs: hostPIDs, webHelperPIDs: hostProcesses.webHelper)
            if visibleWindowOwnerPIDs(matching: knownPIDs).isEmpty {
                Task { @MainActor in
                    try? await startProgramUntilSpawned(
                        program: program, args: ["steam://open/games"], bottle: bottle
                    )
                }
            }
            return .object(["launched": .bool(true), "alreadyRunning": .bool(true)])
        }

        if SteamLaunchTracker.shared.isLaunching(bottlePath: bottleKey) {
            return .object(["launched": .bool(true), "alreadyLaunching": .bool(true)])
        }

        SteamLaunchTracker.shared.markLaunching(bottlePath: bottleKey)
        let disableIPv6 = await HostIPv6Probe.isIPv6BlackholedAsync()
        SteamLauncher.ensureDownloadConfig(
            steamRoot: program.url.deletingLastPathComponent(), disableIPv6: disableIPv6
        )
        let wineActive = HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) == true
        emitLaunchProgress(
            requestID: requestID,
            stage: wineActive ? "starting_steam" : "starting_wine",
            message: wineActive ? "Starting Steam client..." : "Starting Wine engine and Steam..."
        )
        do {
            try await startProgramUntilSpawned(program: program, args: args, bottle: bottle)
        } catch {
            SteamLaunchTracker.shared.clearLaunching(bottlePath: bottleKey)
            throw error
        }
        return .object(["launched": .bool(true), "alreadyRunning": .bool(false)])
    }

    private func emitLaunchProgress(requestID: Int, stage: String, message: String) {
        writer.sendEvent(id: requestID, data: [
            "component": .string("launch"),
            "stage": .string(stage),
            "message": .string(message)
        ])
    }

    @MainActor
    private func startProgramUntilSpawned(program: Program, args: [String], bottle: Bottle) async throws {
        let env = program.generateEnvironment()
        let plan = LaunchResolver.plan(programURL: program.url, userOverrides: program.settings.overrides)
        let autoOverrides = LauncherType.detect(from: program.url) == nil
            ? SteamLauncher.automaticBackend(for: plan.overrides, executables: [program.url], bottle: bottle)
            : plan.overrides
        let overrides: ProgramOverrides? = autoOverrides.isEmpty ? program.settings.overrides : autoOverrides
        let mergedArgs = plan.launchArguments + args
        let programSettings = program.settings
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let gate = LaunchSpawnGate(continuation)
            Task { @MainActor in
                do {
                    _ = try await Wine.runProgram(
                        at: program.url,
                        args: mergedArgs,
                        bottle: bottle,
                        environment: env,
                        programOverrides: overrides,
                        programSettings: programSettings,
                        gameProfileEnvironment: plan.gameProfileEnvironment,
                        descendantLaunchers: plan.startsLaunchers,
                        onStarted: {
                            gate.resume(.success(()))
                        }
                    )
                    gate.resume(.success(()))
                } catch {
                    gate.resume(.failure(error))
                }
            }
        }
    }
}

private final class LaunchSpawnGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?

    init(_ continuation: CheckedContinuation<Void, any Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<Void, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

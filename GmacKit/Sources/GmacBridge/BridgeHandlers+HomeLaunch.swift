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
    @MainActor
    func launchSteamHomeItem(requestID: Int, params: [String: JSONValue], bottle: Bottle) async throws -> JSONValue {
        guard let appID = params["steamAppId"]?.intValue else {
            throw BridgeError.invalidParams("Missing Steam app ID.")
        }
        emitLaunchProgress(requestID: requestID, stage: "preparing", message: "Preparing game launch...")
        let steamGame = SteamLibrary.enumerate(bottleURL: bottle.url).first { $0.appId == appID }
        let primaryExe = steamGame.flatMap { SteamLibrary.executableURLs(under: $0.installURL).first }
        let savedSettings = primaryExe.flatMap { Program.persistedSettings(for: $0, bottleURL: bottle.url) }
        let extraArgs = savedSettings?.arguments.split(separator: " ").map(String.init) ?? []
        var extraEnv = savedSettings?.environment ?? [:]
        if let locale = savedSettings?.locale, locale != .auto {
            extraEnv["LC_ALL"] = locale.rawValue
        }

        let steamHostPIDs = await SteamLauncher.hostSteamProcessIDs().steam
        let steamAlreadyUp = await SteamLauncher.isClientRunning(bottle: bottle, hostSteamPIDs: steamHostPIDs)
        emitLaunchProgress(
            requestID: requestID,
            stage: steamAlreadyUp ? "launching_game" : "starting_steam",
            message: steamAlreadyUp ? "Launching game via Steam..." : "Starting Steam engine for game launch..."
        )

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let gate = LaunchSpawnGate(continuation)
            do {
                let launchTask = try SteamLauncher.launch(
                    appId: appID,
                    bottle: bottle,
                    installURL: steamGame?.installURL,
                    clientIsRunning: steamAlreadyUp,
                    additionalArgs: extraArgs,
                    additionalEnvironment: extraEnv,
                    onOutput: { output in
                        if case .started = output {
                            gate.resume(.success(()))
                        }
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
        return .object(["launched": .bool(true)])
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
    func launcherStatus(params: [String: JSONValue]) async -> JSONValue {
        let bottlePath = params["bottlePath"]?.stringValue
        let programName = params["programName"]?.stringValue
        let canonicalBottle = bottlePath.flatMap {
            $0.isEmpty ? nil : Self.canonicalBottlePath(URL(filePath: $0))
        }
        let bottleURL = canonicalBottle.map { URL(filePath: $0) }

        let hostProcesses = await SteamLauncher.hostSteamProcessIDs()
        let steamPIDs = hostProcesses.steam
        let webHelperPIDs = hostProcesses.webHelper
        let steamWindowPIDs = visibleWindowOwnerPIDs(matching: steamPIDs.union(webHelperPIDs))
        let steamUiReady = !webHelperPIDs.isEmpty && !steamWindowPIDs.isEmpty
        let wineserverRunning = bottleURL.map {
            HostProcessInspector.hasRunningWineserver(inBottleAt: $0) == true
        } ?? HostProcessInspector.hasRunningWineserver()
        let activeWineProcesses = HostProcessInspector.runningWineExeCount(inBottleAt: bottleURL)
        let programRunning = programName.flatMap { name -> Bool? in
            guard !name.isEmpty else { return nil }
            return HostProcessInspector.isProcessRunning(imageName: name, inBottleAt: bottleURL) ?? false
        }

        let tracker = SteamLaunchTracker.shared
        let wasLaunching = if let canonicalBottle {
            tracker.isLaunching(bottlePath: canonicalBottle)
        } else {
            tracker.isAnyLaunching()
        }

        if steamUiReady, wasLaunching {
            if let canonicalBottle {
                tracker.clearLaunching(bottlePath: canonicalBottle)
            } else {
                tracker.clearAllLaunching()
            }
            activateRunningSteamWindows(steamPIDs: steamPIDs, webHelperPIDs: webHelperPIDs)
        }

        let isLaunching = if let canonicalBottle {
            tracker.isLaunching(bottlePath: canonicalBottle)
        } else {
            tracker.isAnyLaunching()
        }

        return .object([
            "steamRunning": .bool(!steamPIDs.isEmpty),
            "steamUiReady": .bool(steamUiReady),
            "steamLaunching": .bool(isLaunching),
            "wineserverRunning": .bool(wineserverRunning),
            "activeWineProcesses": .int(activeWineProcesses),
            "programRunning": programRunning.map { .bool($0) } ?? .null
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

    func visibleWindowOwnerPIDs(matching targetPIDs: Set<pid_t>) -> [pid_t] {
        Self.visibleWindowOwnerPIDs(matching: targetPIDs)
    }

    nonisolated static func visibleWindowOwnerPIDs(matching targetPIDs: Set<pid_t>) -> [pid_t] {
        guard !targetPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]]
        else {
            return []
        }

        var maxAreaByPID: [pid_t: Double] = [:]
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  let pidValue = window[kCGWindowOwnerPID as String] as? NSNumber,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 200,
                  height >= 100
            else {
                continue
            }
            let pid = pid_t(pidValue.int32Value)
            guard targetPIDs.contains(pid) else { continue }
            let area = width * height
            maxAreaByPID[pid] = max(maxAreaByPID[pid] ?? 0, area)
        }

        return maxAreaByPID
            .sorted { $0.value > $1.value }
            .map(\.key)
    }

    @MainActor
    func activateRunningSteamWindows(steamPIDs: Set<Int32>, webHelperPIDs: Set<Int32>) {
        let knownPIDs = steamPIDs.union(webHelperPIDs)
        let visiblePIDs = visibleWindowOwnerPIDs(matching: knownPIDs)
        if !visiblePIDs.isEmpty {
            for pid in visiblePIDs {
                if let app = NSRunningApplication(processIdentifier: pid) {
                    app.activate(options: [.activateAllWindows])
                }
            }
            return
        }

        let wineRoot = GmacWineInstaller.libraryFolder.path(percentEncoded: false)
        var candidates: [NSRunningApplication] = []
        for pid in knownPIDs {
            if let app = NSRunningApplication(processIdentifier: pid) {
                candidates.append(app)
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let path = app.executableURL?.path(percentEncoded: false), path.hasPrefix(wineRoot) {
                candidates.append(app)
            }
        }

        var seen = Set<pid_t>()
        for app in candidates where seen.insert(app.processIdentifier).inserted {
            if app.activationPolicy == .regular {
                app.activate(options: [.activateAllWindows])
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

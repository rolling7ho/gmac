//
//  Wine+GracefulShutdown.swift
//  GmacKit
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
import os.log

private let shutdownLogger = Logger(
    subsystem: Bundle.gmacBundleIdentifier,
    category: "Wine.GracefulShutdown"
)

/// Injected teardown hooks used by `Wine.stopBottleGracefully` so shutdown ordering
/// and process policy can be verified cleanly in unit tests.
struct GracefulShutdownActions {
    let hasRunningWineserver: @MainActor () async -> Bool
    let runningUserExes: @MainActor () async -> Set<String>
    let requestSteamShutdown: @MainActor () -> Void
    let forceKillWineserver: @MainActor () async -> Void
    let sweepServerless: @MainActor () -> Int
    let invalidateCaches: @MainActor () -> Void
}

public extension Wine {
    /// Evaluates whether stopping a bottle should grant launchers a bounded grace window
    /// to finish post-exit work (such as Rockstar cloud save uploads or Steam shutdown)
    /// before force-killing `wineserver`.
    ///
    /// Returns `(false, false)` whenever a game or non-launcher user executable is still
    /// running so force-stopping an active or hung game stays immediate.
    static func shouldWaitForGracefulLauncherExit(
        runningUserExes: Set<String>
    ) -> (waitForGracefulLaunchers: Bool, requestSteamShutdown: Bool) {
        let lowerRunning = Set(runningUserExes.map { $0.lowercased() })
        guard !lowerRunning.isEmpty else {
            return (false, false)
        }

        let gracefulLaunchers = Set(
            LauncherType.allCases.flatMap(\.gracefulExitExecutables).map { $0.lowercased() }
        )
        var knownLauncherImages: Set<String> = [
            "steam.exe",
            "steamerrorreporter.exe",
            "steam_monitor.exe",
            "rockstarerrorhandler.exe"
        ]
        for launcher in LauncherType.allCases {
            knownLauncherImages.formUnion(launcher.helperExecutables.map { $0.lowercased() })
            knownLauncherImages.formUnion(launcher.chainExecutables.map { $0.lowercased() })
            knownLauncherImages.formUnion(launcher.backgroundServiceExecutables.map { $0.lowercased() })
            knownLauncherImages.formUnion(launcher.gracefulExitExecutables.map { $0.lowercased() })
        }

        // Only grant a grace window when every active user process is a known launcher,
        // helper, or background service rather than a game process.
        guard lowerRunning.isSubset(of: knownLauncherImages) else {
            return (false, false)
        }

        let waitForGraceful = !lowerRunning.isDisjoint(with: gracefulLaunchers)
        let requestSteam = lowerRunning.contains("steam.exe")
        return (waitForGraceful, requestSteam)
    }

    /// Stops all Wine processes in `bottle`, allowing shutting-down launchers (such as
    /// Rockstar Games Launcher cloud save sync and Steam) a bounded grace window before
    /// terminating `wineserver`, sweeping orphaned serverless processes, and clearing
    /// in-memory launch caches.
    @MainActor
    static func stopBottleGracefully(
        bottle: Bottle,
        launcherGraceTimeout: Duration = .seconds(15),
        steamGraceTimeout: Duration = .seconds(5),
        killWaitTimeout: TimeInterval = 5
    ) async {
        let wineEnv = constructWineEnvironment(for: bottle, environment: [:])
        let steamRoot = SteamLibrary.detectInstall(bottleURL: bottle.url)
        let actions = GracefulShutdownActions(
            hasRunningWineserver: {
                HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url, maxAge: 0) == true
            },
            runningUserExes: {
                Set(HostProcessInspector.runningUserWineExeNames(inBottleAt: bottle.url, maxAge: 0)
                    .map { $0.lowercased() })
            },
            requestSteamShutdown: {
                if let steamRoot {
                    let steamExe = steamRoot.appending(path: "steam.exe")
                    let overrides = Program.persistedOverrides(for: steamExe, bottleURL: bottle.url)
                    Task {
                        _ = try? await Wine.runProgram(
                            at: steamExe, args: ["-shutdown"], bottle: bottle, programOverrides: overrides
                        )
                    }
                }
            },
            forceKillWineserver: {
                await Self.runWineserverKillAndWait(
                    bottleURL: bottle.url, environment: wineEnv, timeout: killWaitTimeout
                )
            },
            sweepServerless: {
                Self.killServerlessEngineProcesses()
            },
            invalidateCaches: {
                Self.invalidateRecentGamingImport(for: bottle.url)
                Self.invalidateRecentImportedScopes(for: bottle.url)
                Self.clearWineserverIPv6State(for: bottle.url)
            }
        )
        await stopBottleGracefully(
            launcherGraceTimeout: launcherGraceTimeout,
            steamGraceTimeout: steamGraceTimeout,
            actions: actions
        )
    }

    @MainActor
    internal static func stopBottleGracefully(
        launcherGraceTimeout: Duration = .seconds(15),
        steamGraceTimeout: Duration = .seconds(5),
        pollInterval: Duration = .milliseconds(250),
        actions: GracefulShutdownActions
    ) async {
        if await actions.hasRunningWineserver() {
            await performGracefulLauncherPhase(
                launcherGraceTimeout: launcherGraceTimeout,
                steamGraceTimeout: steamGraceTimeout,
                pollInterval: pollInterval,
                actions: actions
            )
            if await actions.hasRunningWineserver() {
                await actions.forceKillWineserver()
            }
        }

        _ = actions.sweepServerless()
        actions.invalidateCaches()
    }

    @MainActor
    private static func performGracefulLauncherPhase(
        launcherGraceTimeout: Duration,
        steamGraceTimeout: Duration,
        pollInterval: Duration,
        actions: GracefulShutdownActions
    ) async {
        var currentExes = await actions.runningUserExes()
        let policy = shouldWaitForGracefulLauncherExit(runningUserExes: currentExes)

        if policy.waitForGracefulLaunchers {
            let gracefulImages = Set(
                LauncherType.allCases.flatMap(\.gracefulExitExecutables).map { $0.lowercased() }
            )
            let clock = ContinuousClock()
            let launcherDeadline = clock.now.advanced(by: launcherGraceTimeout)
            while !currentExes.isDisjoint(with: gracefulImages), clock.now < launcherDeadline {
                try? await Task.sleep(for: pollInterval)
                guard await actions.hasRunningWineserver() else { break }
                currentExes = await actions.runningUserExes()
            }
        }

        if policy.requestSteamShutdown,
           await actions.hasRunningWineserver(),
           (await actions.runningUserExes()).contains("steam.exe") {
            actions.requestSteamShutdown()
            let clock = ContinuousClock()
            let steamDeadline = clock.now.advanced(by: steamGraceTimeout)
            while clock.now < steamDeadline {
                try? await Task.sleep(for: pollInterval)
                guard await actions.hasRunningWineserver() else { break }
                if !(await actions.runningUserExes()).contains("steam.exe") {
                    break
                }
            }
        }
    }

    private static func runWineserverKillAndWait(
        bottleURL: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async {
        await Task.detached(priority: .userInitiated) {
            let wineserverURL = GmacWineInstaller.binFolder.appending(path: "wineserver")
            let process = Process()
            process.executableURL = wineserverURL
            process.arguments = ["-k"]
            process.currentDirectoryURL = wineserverURL.deletingLastPathComponent()
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                shutdownLogger.error("Failed to kill wineserver: \(error.localizedDescription)")
                return
            }

            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                let serverAlive = HostProcessInspector.hasRunningWineserver(inBottleAt: bottleURL, maxAge: 0) == true
                if !process.isRunning, !serverAlive {
                    break
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }.value
    }
}

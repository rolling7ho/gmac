//
//  SteamLauncher+Readiness.swift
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

extension SteamLauncher {
    private static let consoleStartupMarker = "System startup time:"

    /// Returns the byte length of `logs/console_log.txt`, or `0` if absent.
    static func consoleLogLength(steamRoot: URL) -> UInt64 {
        let logURL = steamRoot.appending(path: "logs").appending(path: "console_log.txt")
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path(percentEncoded: false))
        return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// Returns whether Steam has written its startup completion marker to
    /// `logs/console_log.txt` after `offset`, accounting for log rotation or truncation.
    static func hasConsoleLogStartupCompleted(steamRoot: URL, afterOffset offset: UInt64) -> Bool {
        let logURL = steamRoot.appending(path: "logs").appending(path: "console_log.txt")
        guard let handle = try? FileHandle(forReadingFrom: logURL) else {
            return false
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else {
            return false
        }
        let readOffset: UInt64 = fileSize < offset ? 0 : offset
        do {
            try handle.seek(toOffset: readOffset)
            guard let data = try handle.readToEnd(),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii)
            else {
                return false
            }
            return text.contains(consoleStartupMarker)
        } catch {
            return false
        }
    }

    /// Waits until a cold Steam client finishes startup before dispatching `-applaunch`.
    ///
    /// Considers startup complete once `System startup time:` appears in Steam's
    /// console log, or after `steamwebhelper.exe` stays alive for `webHelperFallbackDelay`
    /// if console logging is disabled. Stops waiting if `steam.exe` exits early or
    /// `timeout` elapses.
    @MainActor
    @discardableResult
    static func waitForColdClientReady(
        hasSteamProcess: @MainActor () async -> Bool,
        hasWebHelperProcess: @MainActor () async -> Bool,
        hasStartupCompleted: @MainActor () -> Bool,
        timeout: Duration = .seconds(90),
        webHelperFallbackDelay: Duration = .seconds(8),
        pollInterval: Duration = .milliseconds(500)
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var webHelperFirstSeenAt: ContinuousClock.Instant?

        while clock.now < deadline {
            if hasStartupCompleted() {
                return await hasSteamProcess()
            }
            let steamAlive = await hasSteamProcess()
            if !steamAlive {
                return false
            }
            if await hasWebHelperProcess() {
                if let firstSeen = webHelperFirstSeenAt {
                    if firstSeen.duration(to: clock.now) >= webHelperFallbackDelay {
                        return true
                    }
                } else {
                    webHelperFirstSeenAt = clock.now
                }
            } else {
                webHelperFirstSeenAt = nil
            }
            try? await Task.sleep(for: pollInterval)
        }

        if hasStartupCompleted() {
            return await hasSteamProcess()
        }
        return await hasSteamProcess()
    }

    /// Prepares Steam and any chained launchers ahead of `-applaunch`.
    @MainActor
    static func prepareClientAndLaunchersForGame(
        steamRoot: URL,
        steamExe: URL,
        bottle: Bottle,
        clientIsRunning: Bool,
        chainedLaunchers: [LauncherType]
    ) async {
        let running = clientIsRunning ? Set<Int32>() : await hostSteamPIDs()
        let alreadyUp = if clientIsRunning {
            true
        } else {
            await isClientRunning(bottle: bottle, hostSteamPIDs: running)
        }
        if !alreadyUp {
            Wine.killServerlessEngineProcesses()
            let consoleOffset = consoleLogLength(steamRoot: steamRoot)
            let pidStarted = await startClientIfNeeded(
                isRunning: { false },
                start: { startClient(steamExe: steamExe, bottle: bottle) },
                hasStarted: { await !hostSteamPIDs().subtracting(running).isEmpty }
            )
            if pidStarted {
                await waitForColdClientReady(
                    hasSteamProcess: {
                        await isClientRunning(bottle: bottle, hostSteamPIDs: hostSteamPIDs())
                    },
                    hasWebHelperProcess: {
                        HostProcessInspector.isProcessRunning(
                            imageName: "steamwebhelper.exe",
                            inBottleAt: bottle.url,
                            maxAge: 0
                        ) == true
                    },
                    hasStartupCompleted: {
                        hasConsoleLogStartupCompleted(steamRoot: steamRoot, afterOffset: consoleOffset)
                    }
                )
            }
        } else if !chainedLaunchers.isEmpty {
            await waitForChainedLaunchersBeforeLaunch(launchers: chainedLaunchers, bottle: bottle)
        }
    }

    /// Waits for graceful-exit chained launchers (such as Rockstar `Launcher.exe`
    /// flushing cloud saves) before relaunching, then terminates lingering
    /// helper or background service processes once the launcher has exited.
    @MainActor
    static func waitForChainedLaunchersBeforeLaunch(
        launchers: [LauncherType],
        bottle: Bottle,
        graceTimeout: Duration = .seconds(15),
        pollInterval: Duration = .milliseconds(250)
    ) async {
        await waitForChainedLaunchersBeforeLaunch(
            launchers: launchers,
            graceTimeout: graceTimeout,
            pollInterval: pollInterval,
            runningProcessNames: {
                Set(HostProcessInspector.runningUserWineExeNames(inBottleAt: bottle.url, maxAge: 0)
                    .map { $0.lowercased() })
            },
            forceTerminateImages: { images in
                await Wine.forceKillProcesses(named: images, bottle: bottle)
            }
        )
    }

    @MainActor
    static func waitForChainedLaunchersBeforeLaunch(
        launchers: [LauncherType],
        graceTimeout: Duration = .seconds(15),
        pollInterval: Duration = .milliseconds(250),
        runningProcessNames: @MainActor () async -> Set<String>,
        forceTerminateImages: @MainActor ([String]) async -> Void
    ) async {
        guard !launchers.isEmpty else {
            return
        }
        let gracefulExes = Set(launchers.flatMap(\.gracefulExitExecutables).map { $0.lowercased() })
        let allHelpers = launchers.flatMap { launcher in
            launcher.chainExecutables + launcher.backgroundServiceExecutables
        }
        var helperCanonicalByLower: [String: String] = [:]
        for helper in allHelpers {
            let lower = helper.lowercased()
            if !gracefulExes.contains(lower), helperCanonicalByLower[lower] == nil {
                helperCanonicalByLower[lower] = helper
            }
        }
        let helperLowerSet = Set(helperCanonicalByLower.keys)
        guard !gracefulExes.isEmpty || !helperLowerSet.isEmpty else {
            return
        }

        var running = await runningProcessNames()
        if running.isDisjoint(with: gracefulExes), running.isDisjoint(with: helperLowerSet) {
            return
        }

        let deadline = ContinuousClock.now.advanced(by: graceTimeout)
        while !running.isDisjoint(with: gracefulExes), ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollInterval)
            running = await runningProcessNames()
        }

        // Do not kill helpers or background services while the graceful launcher itself is still active.
        guard running.isDisjoint(with: gracefulExes) else {
            return
        }

        let lingeringHelpers = helperLowerSet
            .intersection(running)
            .sorted()
            .compactMap { helperCanonicalByLower[$0] }
        guard !lingeringHelpers.isEmpty else {
            return
        }

        await forceTerminateImages(lingeringHelpers)
        try? await Task.sleep(for: pollInterval)
    }
}

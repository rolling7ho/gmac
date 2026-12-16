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
    enum ConsoleLogStartupState: Equatable, Sendable {
        case inactive
        case inProgress
        case completed
    }

    private static let consoleStartupMarker = "System startup time:"
    private static let consoleClientVersionMarker = "Client version:"
    private static let consoleLogStartMarker = "Console Log Start"
    private static let consoleTailWindowBytes: UInt64 = 65_536

    /// Returns the byte length of `logs/console_log.txt`, or `0` if absent.
    static func consoleLogLength(steamRoot: URL) -> UInt64 {
        let logURL = steamRoot.appending(path: "logs").appending(path: "console_log.txt")
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path(percentEncoded: false))
        return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// Inspects `logs/console_log.txt` beyond `offset` and distinguishes between
    /// no new output (`.inactive`), active startup output (`.inProgress`), and
    /// startup completion (`.completed`).
    static func consoleLogStartupState(steamRoot: URL, afterOffset offset: UInt64) -> ConsoleLogStartupState {
        let logURL = steamRoot.appending(path: "logs").appending(path: "console_log.txt")
        guard let handle = try? FileHandle(forReadingFrom: logURL) else {
            return .inactive
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else {
            return .inactive
        }
        let readOffset: UInt64 = fileSize < offset ? 0 : offset
        guard readOffset < fileSize else {
            return .inactive
        }
        do {
            try handle.seek(toOffset: readOffset)
            guard let data = try handle.readToEnd(), !data.isEmpty,
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii),
                  !text.isEmpty
            else {
                return .inactive
            }
            return text.contains(consoleStartupMarker) ? .completed : .inProgress
        } catch {
            return .inactive
        }
    }

    /// Returns whether Steam has written its startup completion marker to
    /// `logs/console_log.txt` after `offset`, accounting for log rotation or truncation.
    static func hasConsoleLogStartupCompleted(steamRoot: URL, afterOffset offset: UInt64) -> Bool {
        consoleLogStartupState(steamRoot: steamRoot, afterOffset: offset) == .completed
    }

    /// Returns the file offset of the active Steam session header in `logs/console_log.txt`
    /// when a recent startup has not yet logged `System startup time:`, or `nil` otherwise.
    static func latestSessionStartupOffset(
        steamRoot: URL,
        maxAge: TimeInterval = 180
    ) -> UInt64? {
        let logURL = steamRoot.appending(path: "logs").appending(path: "console_log.txt")
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path(percentEncoded: false))
        guard let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value,
              fileSize > 0,
              let modifiedAt = attrs?[.modificationDate] as? Date,
              Date().timeIntervalSince(modifiedAt) <= maxAge
        else {
            return nil
        }

        guard let handle = try? FileHandle(forReadingFrom: logURL) else {
            return nil
        }
        defer { try? handle.close() }

        let windowStart: UInt64 = fileSize > consoleTailWindowBytes ? fileSize - consoleTailWindowBytes : 0
        do {
            try handle.seek(toOffset: windowStart)
            guard let data = try handle.readToEnd(), !data.isEmpty else {
                return nil
            }
            let versionMarker = data.range(of: Data(consoleClientVersionMarker.utf8), options: .backwards)
            let startMarker = data.range(of: Data(consoleLogStartMarker.utf8), options: .backwards)
            let latestMarker: Range<Data.Index>? = switch (versionMarker, startMarker) {
            case let (lhs?, rhs?):
                lhs.lowerBound >= rhs.lowerBound ? lhs : rhs
            case let (lhs?, nil):
                lhs
            case let (nil, rhs?):
                rhs
            case (nil, nil):
                nil
            }
            guard let markerRange = latestMarker else {
                return nil
            }
            let tailSlice = data[markerRange.lowerBound...]
            if tailSlice.range(of: Data(consoleStartupMarker.utf8)) != nil {
                return nil
            }
            return windowStart + UInt64(markerRange.lowerBound)
        } catch {
            return nil
        }
    }

    /// Waits until a cold Steam client finishes startup before dispatching `-applaunch`.
    ///
    /// Considers startup complete once `System startup time:` appears in Steam's
    /// console log, or after `steamwebhelper.exe` stays alive for `webHelperFallbackDelay`
    /// when console logging is disabled (`hasConsoleLogActivity` is not `true`). Stops
    /// waiting if `steam.exe` exits early or `timeout` elapses.
    @MainActor
    @discardableResult
    static func waitForColdClientReady(
        hasSteamProcess: @MainActor () async -> Bool,
        hasWebHelperProcess: @MainActor () async -> Bool,
        hasStartupCompleted: @MainActor () -> Bool,
        hasConsoleLogActivity: (@MainActor () -> Bool)? = nil,
        timeout: Duration = .seconds(120),
        webHelperFallbackDelay: Duration = .seconds(15),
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
            if hasConsoleLogActivity?() == true {
                webHelperFirstSeenAt = nil
            } else if await hasWebHelperProcess() {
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
        chainedLaunchers: [LauncherType],
        gameExecutables: [String] = [],
        onStage: (@MainActor (String, String) -> Void)? = nil
    ) async throws {
        if !chainedLaunchers.isEmpty {
            await waitForChainedLaunchersBeforeLaunch(
                launchers: chainedLaunchers,
                bottle: bottle,
                activeGameExecutables: gameExecutables,
                onWaiting: {
                    onStage?("cleaning_launcher", "Waiting for previous launcher session to close...")
                }
            )
        }

        let alreadyUp = if clientIsRunning {
            true
        } else {
            await isClientRunning(bottle: bottle, hostSteamPIDs: hostSteamPIDs())
        }

        if !alreadyUp {
            try await ensureColdClientReadyWithRetry(
                steamRoot: steamRoot, steamExe: steamExe, bottle: bottle, onStage: onStage
            )
            return
        }

        if let inProgressOffset = latestSessionStartupOffset(steamRoot: steamRoot) {
            try await awaitInProgressClientOrRecover(
                steamRoot: steamRoot,
                steamExe: steamExe,
                bottle: bottle,
                consoleOffset: inProgressOffset,
                onStage: onStage
            )
        }
    }

    @MainActor
    private static func ensureColdClientReadyWithRetry(
        steamRoot: URL,
        steamExe: URL,
        bottle: Bottle,
        onStage: (@MainActor (String, String) -> Void)?
    ) async throws {
        for attempt in 0 ..< 2 {
            if attempt == 0 {
                Wine.killServerlessEngineProcesses()
            } else {
                onStage?("retrying_steam", "Retrying Steam startup after clean reset...")
                resetBottleBeforeSteamRetry(bottle: bottle)
            }
            if await startColdClientAndWait(
                steamRoot: steamRoot,
                steamExe: steamExe,
                bottle: bottle,
                onStage: onStage
            ) {
                return
            }
        }
        throw SteamLaunchError.clientStartupFailed
    }

    @MainActor
    private static func awaitInProgressClientOrRecover(
        steamRoot: URL,
        steamExe: URL,
        bottle: Bottle,
        consoleOffset: UInt64,
        onStage: (@MainActor (String, String) -> Void)?
    ) async throws {
        onStage?("waiting_steam_ready", "Waiting for Steam to finish signing in...")
        let ready = await waitForClientReadiness(
            steamRoot: steamRoot,
            bottle: bottle,
            consoleOffset: consoleOffset,
            forceConsoleActivity: true
        )
        guard !ready else { return }

        onStage?("retrying_steam", "Retrying Steam startup after clean reset...")
        resetBottleBeforeSteamRetry(bottle: bottle)
        let recovered = await startColdClientAndWait(
            steamRoot: steamRoot,
            steamExe: steamExe,
            bottle: bottle,
            onStage: onStage
        )
        if !recovered {
            throw SteamLaunchError.clientStartupFailed
        }
    }

    @MainActor
    private static func resetBottleBeforeSteamRetry(bottle: Bottle) {
        guard HostProcessInspector.runningUserWineExeCount(inBottleAt: bottle.url, maxAge: 0) == 0 else {
            return
        }
        Wine.killBottleAndWait(bottle: bottle, timeout: 5)
        Wine.invalidateRecentGamingImport(for: bottle.url)
        Wine.invalidateRecentImportedScopes(for: bottle.url)
    }

    @MainActor
    private static func startColdClientAndWait(
        steamRoot: URL,
        steamExe: URL,
        bottle: Bottle,
        onStage: (@MainActor (String, String) -> Void)?
    ) async -> Bool {
        let consoleOffset = consoleLogLength(steamRoot: steamRoot)
        let running = await hostSteamPIDs()
        onStage?("starting_steam", "Starting Steam client...")
        let pidStarted = await startClientIfNeeded(
            isRunning: { false },
            start: { startClient(steamExe: steamExe, bottle: bottle) },
            hasStarted: { await !hostSteamPIDs().subtracting(running).isEmpty },
            timeout: .seconds(45)
        )
        guard pidStarted else {
            return false
        }
        onStage?("waiting_steam_ready", "Waiting for Steam to finish signing in...")
        return await waitForClientReadiness(
            steamRoot: steamRoot,
            bottle: bottle,
            consoleOffset: consoleOffset,
            forceConsoleActivity: false
        )
    }

    @MainActor
    private static func waitForClientReadiness(
        steamRoot: URL,
        bottle: Bottle,
        consoleOffset: UInt64,
        forceConsoleActivity: Bool
    ) async -> Bool {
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
            },
            hasConsoleLogActivity: {
                forceConsoleActivity
                    || consoleLogStartupState(steamRoot: steamRoot, afterOffset: consoleOffset) != .inactive
            }
        )
    }
}

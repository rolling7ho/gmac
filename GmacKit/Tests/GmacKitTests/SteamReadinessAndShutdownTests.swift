//
//  SteamReadinessAndShutdownTests.swift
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

@Suite("Steam Readiness and Graceful Bottle Shutdown Tests")
struct SteamReadinessAndShutdownTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "steam_readiness_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    @Test("hasConsoleLogStartupCompleted ignores earlier entries and handles log truncation")
    func consoleLogStartupDetectionRespectsOffsetAndRotation() throws {
        let steamRoot = tempRoot.appending(path: "Steam-\(UUID().uuidString)")
        let logsDir = steamRoot.appending(path: "logs")
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let consoleLog = logsDir.appending(path: "console_log.txt")

        let priorContent = "[2026-12-12 08:00:00] System startup time: 25.00 seconds\n"
        try Data(priorContent.utf8).write(to: consoleLog)
        let offset = SteamLauncher.consoleLogLength(steamRoot: steamRoot)
        #expect(!SteamLauncher.hasConsoleLogStartupCompleted(steamRoot: steamRoot, afterOffset: offset))

        let appended = priorContent + "[2026-12-12 08:05:00] System startup time: 26.40 seconds\n"
        try Data(appended.utf8).write(to: consoleLog)
        #expect(SteamLauncher.hasConsoleLogStartupCompleted(steamRoot: steamRoot, afterOffset: offset))

        // Smaller file than the prior offset simulates log rotation or truncation.
        let rotated = "[2026-12-12 08:10:00] System startup time: 19.10 seconds\n"
        try Data(rotated.utf8).write(to: consoleLog)
        #expect(SteamLauncher.hasConsoleLogStartupCompleted(steamRoot: steamRoot, afterOffset: 10_000))
    }

    @Test("waitForColdClientReady waits for console startup completion")
    @MainActor func waitForColdClientReadyWaitsForConsoleMarker() async {
        var polls = 0
        let ready = await SteamLauncher.waitForColdClientReady(
            hasSteamProcess: { true },
            hasWebHelperProcess: { true },
            hasStartupCompleted: {
                polls += 1
                return polls >= 3
            },
            timeout: .seconds(5),
            webHelperFallbackDelay: .seconds(10),
            pollInterval: .milliseconds(10)
        )

        #expect(ready)
        #expect(polls == 3)
    }

    @Test("waitForColdClientReady falls back to live webhelper when console log is absent")
    @MainActor func waitForColdClientReadyWebHelperFallback() async {
        let ready = await SteamLauncher.waitForColdClientReady(
            hasSteamProcess: { true },
            hasWebHelperProcess: { true },
            hasStartupCompleted: { false },
            timeout: .seconds(5),
            webHelperFallbackDelay: .milliseconds(30),
            pollInterval: .milliseconds(10)
        )

        #expect(ready)
    }

    @Test("waitForColdClientReady stops waiting when Steam exits early or times out")
    @MainActor func waitForColdClientReadyHandlesEarlyExitAndTimeout() async {
        let exitedEarly = await SteamLauncher.waitForColdClientReady(
            hasSteamProcess: { false },
            hasWebHelperProcess: { false },
            hasStartupCompleted: { false },
            timeout: .seconds(5),
            webHelperFallbackDelay: .seconds(1),
            pollInterval: .milliseconds(10)
        )
        #expect(!exitedEarly)

        let timedOut = await SteamLauncher.waitForColdClientReady(
            hasSteamProcess: { true },
            hasWebHelperProcess: { false },
            hasStartupCompleted: { false },
            timeout: .milliseconds(40),
            webHelperFallbackDelay: .seconds(1),
            pollInterval: .milliseconds(10)
        )
        #expect(timedOut)
    }

    @Test("waitForChainedLaunchersBeforeLaunch waits for Launcher.exe then cleans lingering services")
    @MainActor func chainedLauncherWaitAndCleanupOrder() async {
        var polls = 0
        var terminatedBatches: [[String]] = []

        await SteamLauncher.waitForChainedLaunchersBeforeLaunch(
            launchers: [.rockstar],
            graceTimeout: .seconds(2),
            pollInterval: .milliseconds(10),
            runningProcessNames: {
                polls += 1
                if polls < 3 {
                    return ["steam.exe", "launcher.exe", "socialclubhelper.exe", "rockstarservice.exe"]
                }
                return ["steam.exe", "socialclubhelper.exe", "rockstarservice.exe"]
            },
            forceTerminateImages: { images in
                terminatedBatches.append(images)
            }
        )

        #expect(polls == 3)
        #expect(terminatedBatches == [["RockstarService.exe", "SocialClubHelper.exe"]])
    }

    @Test("waitForChainedLaunchersBeforeLaunch does not kill helpers if Launcher.exe never exits")
    @MainActor func chainedLauncherSkipsKillWhenLauncherStillActive() async {
        var terminatedBatches: [[String]] = []

        await SteamLauncher.waitForChainedLaunchersBeforeLaunch(
            launchers: [.rockstar],
            graceTimeout: .milliseconds(35),
            pollInterval: .milliseconds(10),
            runningProcessNames: {
                ["steam.exe", "launcher.exe", "rockstarservice.exe"]
            },
            forceTerminateImages: { images in
                terminatedBatches.append(images)
            }
        )

        #expect(terminatedBatches.isEmpty)
    }

    @Test("shouldWaitForGracefulLauncherExit skips grace delay when a game is running")
    func gracefulPolicyForLauncherVsGame() {
        let launcherOnly = Wine.shouldWaitForGracefulLauncherExit(
            runningUserExes: ["steam.exe", "Launcher.exe", "RockstarService.exe"]
        )
        #expect(launcherOnly.waitForGracefulLaunchers)
        #expect(launcherOnly.requestSteamShutdown)

        let steamOnly = Wine.shouldWaitForGracefulLauncherExit(
            runningUserExes: ["steam.exe", "steamwebhelper.exe"]
        )
        #expect(!steamOnly.waitForGracefulLaunchers)
        #expect(steamOnly.requestSteamShutdown)

        let activeGame = Wine.shouldWaitForGracefulLauncherExit(
            runningUserExes: ["steam.exe", "Launcher.exe", "GTA5_Enhanced.exe"]
        )
        #expect(!activeGame.waitForGracefulLaunchers)
        #expect(!activeGame.requestSteamShutdown)
    }

    @Test("stopBottleGracefully follows ordered shutdown and invalidates bottle caches")
    @MainActor func stopBottleGracefullyOrderingAndCacheInvalidation() async {
        let bottleURL = tempRoot.appending(path: "Bottle-\(UUID().uuidString)")
        let bottle = Bottle(bottleUrl: bottleURL)

        Wine.recordRecentGamingImport(for: bottle.url, body: "[HKCU\\Software\\Wine]")
        Wine.recordImportedScopes(
            [(key: #"HKCU\Software\Wine\DllOverrides"#, overrides: ["d3d11": "n,b"])],
            bottle: bottle
        )

        var events: [String] = []
        var serverRunning = true
        var polls = 0

        let actions = GracefulShutdownActions(
            hasRunningWineserver: { serverRunning },
            runningUserExes: {
                polls += 1
                return polls < 3 ? ["steam.exe", "launcher.exe"] : ["steam.exe"]
            },
            requestSteamShutdown: {
                events.append("steam-shutdown")
                serverRunning = false
            },
            forceKillWineserver: {
                events.append("wineserver-kill")
                serverRunning = false
            },
            sweepServerless: {
                events.append("sweep-serverless")
                return 0
            },
            invalidateCaches: {
                Wine.invalidateRecentGamingImport(for: bottle.url)
                Wine.invalidateRecentImportedScopes(for: bottle.url)
                events.append("invalidate-caches")
            }
        )
        await Wine.stopBottleGracefully(
            launcherGraceTimeout: .seconds(2),
            steamGraceTimeout: .seconds(2),
            pollInterval: .milliseconds(10),
            actions: actions
        )

        #expect(polls >= 3)
        #expect(events == ["steam-shutdown", "sweep-serverless", "invalidate-caches"])
        #expect(!Wine.gamingDocumentBody(bottle: bottle).isEmpty)
        #expect(!Wine.isAlreadyImported(
            "", scopes: [(key: #"HKCU\Software\Wine\DllOverrides"#, overrides: ["d3d11": "n,b"])], bottle: bottle
        ))
    }
}

//
//  SteamLaunchReliabilityTests.swift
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

@MainActor
private final class LockEventRecorder {
    var events: [String] = []
}

@Suite("Steam Launch Reliability and Lock Tests")
struct SteamLaunchReliabilityTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "steam_reliability_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    @Test("consoleLogStartupState distinguishes inactive, inProgress, and completed states")
    func consoleLogStartupStateTransitions() throws {
        let steamRoot = tempRoot.appending(path: "SteamState-\(UUID().uuidString)")
        let logsDir = steamRoot.appending(path: "logs")
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let consoleLog = logsDir.appending(path: "console_log.txt")

        #expect(SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: 0) == .inactive)

        let prior = "[2026-12-16 07:00:00] System startup time: 20.00 seconds\n"
        try Data(prior.utf8).write(to: consoleLog)
        let offset = SteamLauncher.consoleLogLength(steamRoot: steamRoot)
        #expect(SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: offset) == .inactive)

        let midBoot = prior + "[2026-12-16 07:10:00] Client version: 1794536281\n"
        try Data(midBoot.utf8).write(to: consoleLog)
        #expect(SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: offset) == .inProgress)

        let finished = midBoot + "[2026-12-16 07:11:00] System startup time: 60.00 seconds\n"
        try Data(finished.utf8).write(to: consoleLog)
        #expect(SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: offset) == .completed)

        let rotated = "[2026-12-16 07:20:00] Console Log Start\n"
        try Data(rotated.utf8).write(to: consoleLog)
        #expect(SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: 10_000) == .inProgress)
    }

    @Test("latestSessionStartupOffset detects active incomplete sessions and ignores completed or stale logs")
    func latestSessionStartupOffsetBehavior() throws {
        let steamRoot = tempRoot.appending(path: "SteamOffset-\(UUID().uuidString)")
        let logsDir = steamRoot.appending(path: "logs")
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let consoleLog = logsDir.appending(path: "console_log.txt")

        let activeLog = """
        [2026-12-16 07:00:00] Client version: 1794536281
        [2026-12-16 07:00:40] System startup time: 40.00 seconds
        [2026-12-16 07:10:00] Client version: 1794536281
        [2026-12-16 07:10:01] Console Log Start
        """
        try Data(activeLog.utf8).write(to: consoleLog)
        let activeOffset = SteamLauncher.latestSessionStartupOffset(steamRoot: steamRoot, maxAge: 180)
        #expect(activeOffset != nil)
        if let activeOffset {
            let state = SteamLauncher.consoleLogStartupState(steamRoot: steamRoot, afterOffset: activeOffset)
            #expect(state == .inProgress)
        }

        let completedLog = activeLog + "\n[2026-12-16 07:11:00] System startup time: 60.00 seconds\n"
        try Data(completedLog.utf8).write(to: consoleLog)
        #expect(SteamLauncher.latestSessionStartupOffset(steamRoot: steamRoot, maxAge: 180) == nil)

        try Data(activeLog.utf8).write(to: consoleLog)
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now.addingTimeInterval(-600)],
            ofItemAtPath: consoleLog.path(percentEncoded: false)
        )
        #expect(SteamLauncher.latestSessionStartupOffset(steamRoot: steamRoot, maxAge: 180) == nil)
    }

    @Test("waitForColdClientReady ignores webhelper fallback while console log activity is in progress")
    @MainActor func waitForColdClientReadyDefersFallbackDuringActiveConsoleLog() async {
        var polls = 0
        let ready = await SteamLauncher.waitForColdClientReady(
            hasSteamProcess: { true },
            hasWebHelperProcess: { true },
            hasStartupCompleted: {
                polls += 1
                return polls >= 6
            },
            hasConsoleLogActivity: { true },
            timeout: .seconds(5),
            webHelperFallbackDelay: .milliseconds(20),
            pollInterval: .milliseconds(10)
        )

        #expect(ready)
        #expect(polls == 6)
    }

    @Test("waitForChainedLaunchersBeforeLaunch force-kills stuck Launcher.exe only when no game is running")
    @MainActor func chainedLauncherForceKillsStuckLauncherOnlyWhenIdle() async {
        var terminatedWhenIdle: [[String]] = []
        await SteamLauncher.waitForChainedLaunchersBeforeLaunch(
            launchers: [.rockstar],
            activeGameExecutables: ["GTA5_Enhanced.exe"],
            graceTimeout: .milliseconds(35),
            pollInterval: .milliseconds(10),
            forceKillHungGracefulLauncher: true,
            runningProcessNames: {
                ["steam.exe", "launcher.exe", "rockstarservice.exe", "socialclubhelper.exe"]
            },
            forceTerminateImages: { images in
                terminatedWhenIdle.append(images)
            }
        )
        #expect(terminatedWhenIdle == [["Launcher.exe", "RockstarService.exe", "SocialClubHelper.exe"]])

        var terminatedWhilePlaying: [[String]] = []
        await SteamLauncher.waitForChainedLaunchersBeforeLaunch(
            launchers: [.rockstar],
            activeGameExecutables: ["GTA5_Enhanced.exe"],
            graceTimeout: .milliseconds(35),
            pollInterval: .milliseconds(10),
            forceKillHungGracefulLauncher: true,
            runningProcessNames: {
                ["steam.exe", "launcher.exe", "gta5_enhanced.exe", "rockstarservice.exe"]
            },
            forceTerminateImages: { images in
                terminatedWhilePlaying.append(images)
            }
        )
        #expect(terminatedWhilePlaying.isEmpty)
    }

    @Test("Wine.withBottleLaunchLock serializes concurrent operations on the same bottle")
    @MainActor func bottleLaunchLockSerializesConcurrentWork() async {
        let bottleURL = tempRoot.appending(path: "LockBottle-\(UUID().uuidString)")
        let log = LockEventRecorder()

        let firstTask = Task { @MainActor in
            await Wine.withBottleLaunchLock(bottleURL: bottleURL) {
                log.events.append("first:enter")
                try? await Task.sleep(for: .milliseconds(40))
                log.events.append("first:exit")
            }
        }
        let secondTask = Task { @MainActor in
            await Wine.withBottleLaunchLock(bottleURL: bottleURL) {
                log.events.append("second:enter")
                log.events.append("second:exit")
            }
        }
        await firstTask.value
        await secondTask.value

        #expect(log.events == ["first:enter", "first:exit", "second:enter", "second:exit"])
    }
}

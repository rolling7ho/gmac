//
//  SteamLauncher+ChainedLaunchers.swift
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
    private struct ChainedLauncherTargetSets {
        let gracefulCanonicalByLower: [String: String]
        let helperCanonicalByLower: [String: String]

        var gracefulExes: Set<String> { Set(gracefulCanonicalByLower.keys) }
        var helperExes: Set<String> { Set(helperCanonicalByLower.keys) }
        var isEmpty: Bool { gracefulCanonicalByLower.isEmpty && helperCanonicalByLower.isEmpty }
    }

    private static func chainedLauncherTargets(for launchers: [LauncherType]) -> ChainedLauncherTargetSets {
        var gracefulCanonicalByLower: [String: String] = [:]
        for exe in launchers.flatMap(\.gracefulExitExecutables) {
            let lower = exe.lowercased()
            if gracefulCanonicalByLower[lower] == nil {
                gracefulCanonicalByLower[lower] = exe
            }
        }
        var helperCanonicalByLower: [String: String] = [:]
        for helper in launchers.flatMap({ $0.chainExecutables + $0.backgroundServiceExecutables }) {
            let lower = helper.lowercased()
            if gracefulCanonicalByLower[lower] == nil, helperCanonicalByLower[lower] == nil {
                helperCanonicalByLower[lower] = helper
            }
        }
        return ChainedLauncherTargetSets(
            gracefulCanonicalByLower: gracefulCanonicalByLower,
            helperCanonicalByLower: helperCanonicalByLower
        )
    }

    /// Waits for graceful-exit chained launchers (such as Rockstar `Launcher.exe`
    /// flushing cloud saves) before relaunching, then terminates lingering
    /// helper or background service processes once the launcher has exited.
    @MainActor
    static func waitForChainedLaunchersBeforeLaunch(
        launchers: [LauncherType],
        bottle: Bottle,
        activeGameExecutables: [String] = [],
        graceTimeout: Duration = .seconds(35),
        pollInterval: Duration = .milliseconds(250),
        onWaiting: (@MainActor () -> Void)? = nil
    ) async {
        await waitForChainedLaunchersBeforeLaunch(
            launchers: launchers,
            activeGameExecutables: activeGameExecutables,
            graceTimeout: graceTimeout,
            pollInterval: pollInterval,
            forceKillHungGracefulLauncher: true,
            onWaiting: onWaiting,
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
        activeGameExecutables: [String] = [],
        graceTimeout: Duration = .seconds(15),
        pollInterval: Duration = .milliseconds(250),
        forceKillHungGracefulLauncher: Bool = false,
        onWaiting: (@MainActor () -> Void)? = nil,
        runningProcessNames: @MainActor () async -> Set<String>,
        forceTerminateImages: @MainActor ([String]) async -> Void
    ) async {
        let targets = chainedLauncherTargets(for: launchers)
        guard !targets.isEmpty else {
            return
        }

        var running = await runningProcessNames()
        if running.isDisjoint(with: targets.gracefulExes), running.isDisjoint(with: targets.helperExes) {
            return
        }

        if !running.isDisjoint(with: targets.gracefulExes) {
            onWaiting?()
            let deadline = ContinuousClock.now.advanced(by: graceTimeout)
            while !running.isDisjoint(with: targets.gracefulExes), ContinuousClock.now < deadline {
                try? await Task.sleep(for: pollInterval)
                running = await runningProcessNames()
            }
        }

        let lowerActiveGames = Set(activeGameExecutables.map { $0.lowercased() })
        let cleanupTargets = chainedCleanupTargets(
            running: running,
            targets: targets,
            lowerActiveGames: lowerActiveGames,
            forceKillHungGracefulLauncher: forceKillHungGracefulLauncher
        )
        guard !cleanupTargets.isEmpty else {
            return
        }

        await forceTerminateImages(cleanupTargets)
        try? await Task.sleep(for: pollInterval)
    }

    private static func chainedCleanupTargets(
        running: Set<String>,
        targets: ChainedLauncherTargetSets,
        lowerActiveGames: Set<String>,
        forceKillHungGracefulLauncher: Bool
    ) -> [String] {
        if !running.isDisjoint(with: targets.gracefulExes) {
            guard forceKillHungGracefulLauncher, running.isDisjoint(with: lowerActiveGames) else {
                return []
            }
            return targets.gracefulExes
                .union(targets.helperExes)
                .intersection(running)
                .sorted()
                .compactMap { targets.gracefulCanonicalByLower[$0] ?? targets.helperCanonicalByLower[$0] }
        }
        return targets.helperExes
            .intersection(running)
            .sorted()
            .compactMap { targets.helperCanonicalByLower[$0] }
    }
}

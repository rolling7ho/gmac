//
//  SteamClientDriver.swift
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

/// Everything ``SteamClientOrchestrator`` needs from the outside world: process
/// lists, starting the client, launching and killing games, and two lifecycle
/// hooks. The orchestrator owns the sequencing (single-flight client startup,
/// per-game phases, the shared process snapshot); the driver owns the side
/// effects, so tests can script one without Wine.
@MainActor
public protocol SteamClientDriver: AnyObject {
    /// Lower-cased `.exe` names of Wine processes visible to the host.
    ///
    /// Not bottle-scoped, so the orchestrator only uses it to short-circuit
    /// the negative case: an empty answer means nothing is running anywhere,
    /// and the bottle's own process list is not consulted.
    func hostWineImageNames() async -> Set<String>

    /// The bottle's process list, as `tasklist.exe` reports it.
    func processList() async -> [WineProcess]

    /// Starts the Steam client silently. Must return promptly: the client runs
    /// for the whole session and the orchestrator watches for it separately.
    func startClient(steamExe: URL)

    /// Applies Steam's launcher fixes to the bottle. Only called when
    /// ``SteamClientOrchestrator/shouldApplyLauncherFixes(settings:)`` says so.
    func applyLauncherFixes()

    /// Hands `-applaunch` for the game to the running client.
    func launchGame(_ game: SteamGame) throws

    /// Asks one of the bottle's processes to close.
    func killProcess(winePID: Int32) async

    /// The client is up (started here or found already running).
    func clientDidBecomeReady()

    /// The orchestrator is being stopped; release anything started in
    /// ``clientDidBecomeReady()``.
    func shutdown()
}

/// The production driver: Wine, `tasklist.exe`, `ps`, and ``SteamLauncher``.
///
/// `open` so the app can layer session-scoped behavior on the two lifecycle
/// hooks (download monitoring) without the kit knowing about it.
@MainActor
open class WineSteamClientDriver: SteamClientDriver {
    public let bottle: Bottle

    public init(bottle: Bottle) {
        self.bottle = bottle
    }

    /// Reads host Wine `.exe` image names via Darwin process inspection rather
    /// than spawning `/bin/ps` or `tasklist.exe` during polling.
    open func hostWineImageNames() async -> Set<String> {
        let entries = HostProcessInspector.snapshot()
        var names: Set<String> = []
        for entry in entries {
            let candidate = entry.argv0.isEmpty ? entry.execPath : entry.argv0
            let name = (candidate.split(separator: "\\").last ?? Substring(candidate))
                .split(separator: "/").last?
                .lowercased() ?? ""
            if name.hasSuffix(".exe") {
                names.insert(name)
            }
        }
        return names
    }

    /// The lower-cased `.exe` names in a `ps -Ao comm=` listing.
    ///
    /// Wine's processes show their Windows image path as the command, often
    /// with backslashes, so the last backslash-separated component is the
    /// image name. Anything that is not a `.exe` is host noise and dropped.
    public nonisolated static func exeImageNames(inProcessListing output: String) -> Set<String> {
        Set(
            output
                .split(whereSeparator: \.isNewline)
                .compactMap { line in
                    let name = (line.split(separator: "\\").last ?? line).lowercased()
                    return name.hasSuffix(".exe") ? String(name) : nil
                }
        )
    }

    open func processList() async -> [WineProcess] {
        await (try? Wine.listProcesses(for: bottle)) ?? []
    }

    /// `steam.exe -silent` runs for the whole session, so the run is never awaited.
    open func startClient(steamExe: URL) {
        SteamLauncher.startClient(steamExe: steamExe, bottle: bottle)
    }

    /// Through the shared path, which carries the locale, DXVK and
    /// GPU-spoofing settings steamwebhelper needs and not just the compat flag.
    open func applyLauncherFixes() {
        LauncherFixes.apply(to: bottle, launcher: .steam)
    }

    /// Shared with `gmac launch`: resolves the GameDB profile and the user's
    /// overrides, records the bottle for this App ID, and hands `-applaunch`
    /// to the client. The returned task can outlive the game, so it is never
    /// awaited. The install URL is already known, which saves a library rescan.
    open func launchGame(_ game: SteamGame) throws {
        // The orchestrator has started the client or found it running already.
        _ = try SteamLauncher.launch(
            appId: game.appId, bottle: bottle, installURL: game.installURL, clientIsRunning: true
        )
    }

    open func killProcess(winePID: Int32) async {
        await Wine.gracefulKillProcess(winePID: winePID, bottle: bottle)
    }

    open func clientDidBecomeReady() {}

    open func shutdown() {}
}

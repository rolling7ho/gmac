//
//  SteamLauncher.swift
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

/// Errors thrown when launching a Steam game.
public enum SteamLaunchError: LocalizedError, Equatable {
    /// The bottle has no Steam installation.
    case steamNotInstalled
    /// No bottle known to Gmac has that App ID installed.
    case gameNotFound(appId: Int)

    public var errorDescription: String? {
        switch self {
        case .steamNotInstalled:
            String(localized: "steam.launch.error.noClient")
        case let .gameNotFound(appId):
            String(localized: "steam.launch.error.gameNotFound \(appId)")
        }
    }
}

/// The single launch path for Steam games: resolve the game's GameDB profile,
/// then hand `-applaunch` to the Windows client, which owns DRM and the game
/// process itself.
public enum SteamLauncher {
    /// Launches a game through the bottle's Steam client.
    ///
    /// The game's DLL overrides go into the `AppDefaults` entries of its
    /// executables, and the `-applaunch` invocation carries none in its
    /// environment, which every process it starts would inherit and which
    /// outranks their own entries. So the game gets its plan whether the
    /// running client or this invocation starts it, and the client and its
    /// helpers keep DXVK even when `-applaunch` brings them up (#276).
    ///
    /// Starts the client first when it isn't running, the way Play does: with
    /// `-silent`, as a launch of its own, and only then hands over `-applaunch`,
    /// so the client never inherits the game's environment variables. The
    /// returned task is the `-applaunch` invocation. A command-line
    /// caller has to await it: the launch only happens inside the task, and a
    /// process that exits first takes the task with it before Wine has started
    /// anything.
    ///
    /// - Parameters:
    ///   - appId: The Steam App ID to launch.
    ///   - bottle: The bottle whose Steam client to use.
    ///   - installURL: The game's install folder, to save a library rescan when
    ///     the caller already knows it.
    ///   - record: Whether to remember this bottle for the App ID.
    ///   - clientIsRunning: Whether the caller has already made sure the client
    ///     is up, as Play does, which saves checking again.
    ///   - onOutput: Receives the `-applaunch` invocation's output events,
    ///     starting with ``ProcessOutput/started`` once Wine is running it.
    /// - Returns: The client invocation, which finishes with its run result.
    /// - Throws: ``SteamLaunchError/steamNotInstalled`` if the bottle has no client.
    @MainActor
    @discardableResult
    public static func launch(
        appId: Int, bottle: Bottle, installURL: URL? = nil, record: Bool = true,
        clientIsRunning: Bool = false,
        additionalArgs: [String] = [],
        additionalEnvironment: [String: String] = [:],
        onOutput: (@MainActor (ProcessOutput) -> Void)? = nil
    ) throws -> Task<Wine.ProgramRunResult, any Error> {
        guard let steamRoot = SteamLibrary.detectInstall(bottleURL: bottle.url) else {
            throw SteamLaunchError.steamNotInstalled
        }

        if record {
            GameRouting().record(appId: appId, bottleURL: bottle.url)
        }

        let installURL = installURL ?? SteamLibrary.enumerate(bottleURL: bottle.url)
            .first { $0.appId == appId }?.installURL
        let plan = LaunchResolver.plan(
            steamAppId: appId,
            userOverrides: installURL.flatMap { userOverrides(forInstallURL: $0, bottle: bottle) }
        )
        let steamExe = steamRoot.appending(path: "steam.exe")
        let gameExecutables = gameExecutables(installURL: installURL, plan: plan)
        let overrides = automaticBackend(for: plan, installURL: installURL, bottle: bottle)
        let mergedArgs = ["-applaunch", String(appId)] + plan.launchArguments + additionalArgs
        let mergedEnvironment = plan.gameProfileEnvironment.merging(additionalEnvironment) { _, new in new }

        return Task {
            try await Wine.prepareBottlePrefix(bottle: bottle)
            await Wine.syncAudioRegistry(bottle: bottle)
            if !clientIsRunning {
                let running = await hostSteamPIDs()
                await startClientIfNeeded(
                    isRunning: { await isClientRunning(bottle: bottle, hostSteamPIDs: running) },
                    start: { startClient(steamExe: steamExe, bottle: bottle) },
                    hasStarted: { await !hostSteamPIDs().subtracting(running).isEmpty }
                )
            }
            return try await Wine.runProgram(
                at: steamExe, args: mergedArgs, bottle: bottle,
                programOverrides: overrides,
                gameProfileEnvironment: mergedEnvironment,
                // The plan is the game's; steam.exe is only the vehicle. It goes
                // into the game executables' own entries, so it reaches the game
                // whichever process starts it, and the client keeps DXVK even
                // when this invocation is what brings it up.
                overridesApplyToDescendants: true,
                descendantExecutables: gameExecutables,
                descendantLaunchers: plan.startsLaunchers,
                onOutput: onOutput
            )
        }
    }

    /// The plan's overrides, with a translation layer picked for the game's
    /// graphics API when the bottle is on Automatic and nothing chose one.
    ///
    /// Like CrossOver's Auto: a DirectX 12 game gets D3DMetal, a DirectX 9,
    /// OpenGL or Vulkan one Wine's own renderer, and DirectX 11 the bottle's
    /// recommended layer.
    @MainActor
    static func automaticBackend(for plan: LaunchPlan, installURL: URL?, bottle: Bottle) -> ProgramOverrides {
        var overrides = plan.overrides
        guard overrides.graphicsBackend == nil, bottle.settings.graphicsBackend == .recommended,
              let installURL
        else { return overrides }
        let listed = Set(plan.gameExecutables.map { $0.lowercased() })
        let all = SteamLibrary.executableURLs(under: installURL)
        let scanned = listed.isEmpty ? all : all.filter { listed.contains($0.lastPathComponent.lowercased()) }
        guard let api = GraphicsAPIDetector.detect(executables: scanned.isEmpty ? all : scanned),
              let backend = GraphicsAPIDetector.backend(for: api, d3dMetalAvailable: GPTKImporter.isDeployed())
        else { return overrides }
        overrides.graphicsBackend = backend
        return overrides
    }

    /// The executables and overrides of each installed game that needs its
    /// own: a GameDB preset, the user's overrides, or a layer Automatic picks
    /// for its graphics API. Games the bottle's setting already suits are left
    /// out, so they follow the bottle when it changes.
    @MainActor
    static func libraryGamePlans(bottle: Bottle) -> [(executables: [String], overrides: ProgramOverrides)] {
        SteamLibrary.enumerate(bottleURL: bottle.url).compactMap { game in
            let plan = LaunchResolver.plan(
                steamAppId: game.appId, userOverrides: userOverrides(forInstallURL: game.installURL, bottle: bottle)
            )
            let overrides = automaticBackend(for: plan, installURL: game.installURL, bottle: bottle)
            guard !overrides.isEmpty else { return nil }
            return (gameExecutables(installURL: game.installURL, plan: plan), overrides)
        }
    }

    /// What every `steam.exe` run starts with, ahead of its own arguments.
    ///
    /// `-cef-force-gpu` is Chromium's `--ignore-gpu-blocklist`. The blocklist
    /// only trusts NVIDIA, Intel and AMD with GPU rasterization on Direct3D 11,
    /// so on Apple's GPU every page was rasterized on the CPU, under Rosetta,
    /// at the panel's full resolution: Big Picture mode lagged with it. Steam
    /// reads it only when the client starts; a running client ignores it.
    ///
    /// `-no-cef-sandbox` disables the Chromium sandbox in `steamwebhelper.exe`
    /// via `--no-sandbox`. Setting `STEAM_DISABLE_CEF_SANDBOX=1` in the process
    /// environment alone is ignored by Windows `steam.exe`, which otherwise
    /// stalls CEF initialization for over 60 seconds under Wine.
    ///
    /// When the Steam client is already bootstrapped (indicated by `SteamUI.dll`
    /// present and no staged `package/tmp` update), fast-bootstrap flags skip
    /// the blocking manifest download and full executable hash check on every
    /// start unless an update or file verification was explicitly requested.
    static func clientArguments(
        for url: URL,
        args: [String],
        fastBootstrap: Bool? = nil
    ) -> [String] {
        guard url.lastPathComponent.lowercased() == "steam.exe", !args.contains("-shutdown") else {
            return args
        }
        let lowerArgs = Set(args.map { $0.lowercased() })
        var prefix: [String] = []
        if !lowerArgs.contains("-cef-force-gpu") {
            prefix.append("-cef-force-gpu")
        }
        if !lowerArgs.contains("-no-cef-sandbox"), !lowerArgs.contains("-cef-disable-sandbox") {
            prefix.append("-no-cef-sandbox")
        }

        let skipBootstrap = fastBootstrap ?? canSkipBootstrap(steamRoot: url.deletingLastPathComponent())
        let updateRequested = lowerArgs.contains("-verifyfiles")
            || lowerArgs.contains("-forcesteamupdate")
            || lowerArgs.contains("-installupdate")
        if skipBootstrap, !updateRequested {
            let fastFlags = [
                "-noverifyfiles",
                "-nobootstrapperupdate",
                "-skipinitialbootstrap",
                "-norepairfiles",
                "-no-hardware-updater",
                "-nodircheck"
            ]
            for flag in fastFlags where !lowerArgs.contains(flag) {
                prefix.append(flag)
            }
        }
        return prefix + args
    }

    /// Returns whether an existing Steam installation can safely skip the
    /// blocking bootstrapper update check and file verification on startup.
    static func canSkipBootstrap(steamRoot: URL, fileManager: FileManager = .default) -> Bool {
        let steamUI = steamRoot.appending(path: "SteamUI.dll").path(percentEncoded: false)
        let pendingTmp = steamRoot.appending(path: "package").appending(path: "tmp").path(percentEncoded: false)
        return fileManager.fileExists(atPath: steamUI) && !fileManager.fileExists(atPath: pendingTmp)
    }

    /// Hands a `steam://` link, or a command such as `-shutdown`, to the
    /// bottle's client, as Steam's own buttons do: a running client acts on it
    /// and brings its window forward, and one that is not running starts first.
    ///
    /// Runs with the client's own overrides, like ``startClient(steamExe:bottle:)``,
    /// since this invocation may be what starts it.
    @MainActor
    public static func send(_ argument: String, bottle: Bottle) throws {
        guard let steamRoot = SteamLibrary.detectInstall(bottleURL: bottle.url) else {
            throw SteamLaunchError.steamNotInstalled
        }
        let steamExe = steamRoot.appending(path: "steam.exe")
        let overrides = Program.persistedOverrides(for: steamExe, bottleURL: bottle.url)
        Task {
            _ = try? await Wine.runProgram(at: steamExe, args: [argument], bottle: bottle, programOverrides: overrides)
        }
    }

    /// Starts `steam.exe -silent` with the user's own overrides for it, the
    /// way the Programs tab would, so the client's entry matches the one a
    /// game launch writes for it. Runs for the whole session, so it is never
    /// awaited.
    @MainActor
    static func startClient(steamExe: URL, bottle: Bottle) {
        let overrides = Program.persistedOverrides(for: steamExe, bottleURL: bottle.url)
        Task {
            _ = try? await Wine.runProgram(
                at: steamExe, args: ["-silent"], bottle: bottle, programOverrides: overrides
            )
        }
    }

    /// The executable names a game launch scopes the game's plan to: what the
    /// install folder holds, then what the GameDB lists, each name once.
    static func gameExecutables(installURL: URL?, plan: LaunchPlan) -> [String] {
        let found = installURL.map { SteamLibrary.executableURLs(under: $0).map(\.lastPathComponent) } ?? []
        var seen = Set<String>()
        return (found + plan.gameExecutables).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Starts the client when it isn't running, then waits until it is.
    ///
    /// Gives up waiting after `timeout` and lets `-applaunch` go ahead anyway,
    /// which is what happened before the client was started separately.
    ///
    /// - Parameters:
    ///   - isRunning: Whether `steam.exe` is running in the bottle. Asked once.
    ///   - start: Starts `steam.exe -silent`. Must return promptly: the client
    ///     runs for the whole session.
    ///   - hasStarted: Whether the client this started is up. Polled, so it must
    ///     not start a Wine process: on a prefix the start is still booting, a
    ///     poll every few seconds keeps the boot's services alive, and the
    ///     launch's registry import waits on their output until they exit.
    ///   - timeout: How long to wait for the client to appear.
    ///   - pollInterval: How often to look.
    /// - Returns: Whether the client is running.
    @MainActor
    @discardableResult
    static func startClientIfNeeded(
        isRunning: @MainActor () async -> Bool,
        start: @MainActor () -> Void,
        hasStarted: @MainActor () async -> Bool,
        timeout: Duration = .seconds(90),
        pollInterval: Duration = .seconds(2)
    ) async -> Bool {
        if await isRunning() {
            return true
        }
        start()
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var attempt = 0
        while ContinuousClock.now < deadline {
            let stepDelay: Duration = if attempt < 4 {
                min(pollInterval, .milliseconds(250))
            } else if attempt < 8 {
                min(pollInterval, .milliseconds(500))
            } else {
                pollInterval
            }
            attempt += 1
            try? await Task.sleep(for: stepDelay)
            if await hasStarted() {
                return true
            }
        }
        return false
    }

    /// The user's persisted overrides for a game's executables, so settings
    /// tuned in the Programs tab survive a launch from the library or the cli.
    ///
    /// Resolution is read-only: no ``Program`` is materialized, so Play never
    /// writes settings plists for the executables that don't win. Only an
    /// executable with persisted overrides can win, so skipping the default
    /// plists changes nothing for the winner.
    @MainActor
    static func userOverrides(forInstallURL installURL: URL, bottle: Bottle) -> ProgramOverrides? {
        let scanned = Dictionary(
            bottle.programs.compactMap { program in
                program.settings.overrides.map { (program.url.standardizedFileURL, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let candidates = SteamLibrary.executableURLs(under: installURL).map { url in
            // Falls back to a plist read for executables the bottle scan has
            // not reached, so Play works before the Programs tab is opened.
            let overrides = scanned[url.standardizedFileURL]
                ?? Program.persistedOverrides(for: url, bottleURL: bottle.url)
            return ProgramOverrideCandidate(url: url, overrides: overrides ?? ProgramOverrides())
        }
        return SteamLibrary.preferredOverrides(among: candidates)
    }

    /// Finds the installed game an App ID names, and the bottle holding it.
    ///
    /// Narrowing `bottles` to a single bottle chooses where to look, never
    /// whether to look: an App ID that arrives from outside the app may only
    /// ever reach a game the user actually has. The library entry is also what
    /// lets a caller name the game rather than echo the App ID back.
    ///
    /// - Parameters:
    ///   - appId: The Steam App ID to locate.
    ///   - bottles: The bottles to search.
    ///   - routing: The route store to consult.
    /// - Returns: The library entry and the bottle it was found in.
    /// - Throws: ``SteamLaunchError/gameNotFound(appId:)`` when no bottle has it.
    @MainActor
    public static func resolveGame(
        appId: Int, in bottles: [Bottle], routing: GameRouting = GameRouting()
    ) throws -> (game: SteamGame, bottle: Bottle) {
        let bottle = try resolveBottle(appId: appId, in: bottles, routing: routing)
        guard let game = SteamLibrary.enumerate(bottleURL: bottle.url)
            .first(where: { $0.appId == appId })
        else {
            throw SteamLaunchError.gameNotFound(appId: appId)
        }
        return (game, bottle)
    }

    /// Finds the bottle to launch an App ID from: the remembered route when it
    /// still has the game installed, otherwise the first bottle that does.
    ///
    /// - Parameters:
    ///   - appId: The Steam App ID to locate.
    ///   - bottles: The bottles to search.
    ///   - routing: The route store to consult.
    /// - Returns: The bottle holding the game.
    /// - Throws: ``SteamLaunchError/gameNotFound(appId:)`` when no bottle has it.
    @MainActor
    public static func resolveBottle(
        appId: Int, in bottles: [Bottle], routing: GameRouting = GameRouting()
    ) throws -> Bottle {
        let installs: (Bottle) -> Bool = { bottle in
            SteamLibrary.enumerate(bottleURL: bottle.url).contains { $0.appId == appId }
        }

        if let routed = routing.bottleURL(forAppId: appId),
           let bottle = bottles.first(where: { $0.url.standardizedFileURL == routed.standardizedFileURL }),
           installs(bottle) {
            return bottle
        }

        guard let bottle = bottles.first(where: installs) else {
            throw SteamLaunchError.gameNotFound(appId: appId)
        }
        return bottle
    }
}

//
//  WineNativeResolution.swift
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

/// Native-resolution rendering for a bottle's games, with Windows sized to match.
///
/// Needs this edition's engine (4.6.5): on 4.6.4 the mac driver laid out
/// Chromium's cross-process Metal layer in pixels inside a window measured in
/// points, so Steam showed its top-left quarter magnified. Turning the setting
/// off puts both values back.
///
/// Wine's mac driver reports the display in points unless `RetinaMode` is on,
/// and then a game renders at half the panel's pixels and macOS upscales it.
/// With `RetinaMode` the display's original mode is reported at twice its
/// point size, which on a Mac at its default scaling is the panel's real pixels.
/// Wine reads `RetinaMode` for the whole prefix only (never per app), so it is
/// a bottle setting.
///
/// The DPI goes to 192 with it, as Windows does on a 2x panel, so Steam, its
/// installer and updater and every other window come out the size macOS draws
/// its own. Wine stretches a program that is not DPI-aware to that size, which
/// for a game would mean rendering at half resolution again, so each game
/// executable is marked per-monitor DPI-aware through its Image File Execution
/// Options, the per-executable `dpiAwareness` Wine reads at startup, and keeps
/// every pixel.
extension Wine {
    private static let nativeResolutionLogger = Logger(
        subsystem: "com.rolling7ho.Gmac", category: "NativeResolution"
    )

    /// `LogPixels` for a 2x display: 192 DPI.
    static let nativeResolutionDPI = "dword:000000c0"

    private struct CachedGamingImport {
        let body: String
        let importedAt: ContinuousClock.Instant
    }

    @MainActor
    private static var recentGamingImports: [URL: CachedGamingImport] = [:]

    private static let gamingImportMemoWindow: Duration = .seconds(30)

    /// 32-bit programs read the same key: Wine links its `Wow6432Node` twin to it.
    private static let executionOptionsKeys = [
        #"Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"#
    ]

    /// Clears the short-lived memoized gaming registry body after config edits.
    @MainActor
    public static func invalidateRecentGamingImport(for bottleURL: URL) {
        recentGamingImports.removeValue(forKey: bottleURL.standardizedFileURL)
    }

    @MainActor
    static func recordRecentGamingImport(for bottleURL: URL, body: String) {
        guard !body.isEmpty else { return }
        recentGamingImports[bottleURL.standardizedFileURL] = CachedGamingImport(
            body: body,
            importedAt: .now
        )
    }

    /// Returns the unimported gaming registry section body, or empty when nothing changed
    /// since the last successful import within `gamingImportMemoWindow`.
    @MainActor
    static func gamingDocumentBody(
        bottle: Bottle,
        gameExecutables: [String] = [],
        fasterExecutables: Set<String> = [],
        sharpExecutables: Set<String> = []
    ) -> String {
        WineGameMode.apply()
        let executables = dpiAwareExecutables(bottle: bottle, gameExecutables: gameExecutables)
        let body = nativeResolutionDocument(
            bottle: bottle,
            resolvedExecutables: executables,
            fasterExecutables: fasterExecutables,
            sharpExecutables: sharpExecutables
        )
            + steamAutostartRemoval(bottle: bottle)
            + steamGPURecovery(bottle: bottle)
            + steamSmoothScrollDefault(bottle: bottle)
            + steamVideoDecodeDefault(bottle: bottle)
            + launcherAppNapDefaults(bottle: bottle)
            + commandKeyDocument(bottle: bottle)
            + WineGameInput.document(bottle: bottle, resolvedExecutables: executables)
        guard !body.isEmpty else { return "" }
        let key = bottle.url.standardizedFileURL
        if let cached = recentGamingImports[key],
           cached.body == body,
           cached.importedAt.duration(to: .now) < gamingImportMemoWindow {
            return ""
        }
        return body
    }

    /// Readies the runtime and the bottle for a game: the Game Mode bundle,
    /// then native resolution.
    ///
    /// Steam's GPU preference is only ever put back to on: with its web views
    /// software-rendered, Steam's window presents nothing under Wine's mac
    /// driver and stays black.
    ///
    /// - Parameter gameExecutables: Executables this launch starts as games,
    ///   besides every installed Steam game's, which are always covered so a
    ///   game started from inside the Steam client gets the same.
    @MainActor
    static func prepareGaming(
        bottle: Bottle,
        gameExecutables: [String] = [],
        fasterExecutables: Set<String> = [],
        sharpExecutables: Set<String> = [],
        importer: RegistryImporter
    ) async {
        WineGameMode.apply()
        let executables = dpiAwareExecutables(bottle: bottle, gameExecutables: gameExecutables)
        let document = nativeResolutionDocument(
            bottle: bottle,
            resolvedExecutables: executables,
            fasterExecutables: fasterExecutables,
            sharpExecutables: sharpExecutables
        )
            + steamAutostartRemoval(bottle: bottle)
            + steamGPURecovery(bottle: bottle)
            + steamSmoothScrollDefault(bottle: bottle)
            + steamVideoDecodeDefault(bottle: bottle)
            + launcherAppNapDefaults(bottle: bottle)
            + commandKeyDocument(bottle: bottle)
            + WineGameInput.document(bottle: bottle, resolvedExecutables: executables)
        guard !document.isEmpty else { return }
        do {
            try await importer("Windows Registry Editor Version 5.00\n\n" + document, bottle)
        } catch {
            nativeResolutionLogger.error("Could not prepare the bottle for games: \(error.localizedDescription)")
        }
    }

    /// The registry changes native resolution still needs, or an empty string.
    ///
    /// Reads the prefix's `.reg` files first, so a bottle that is already set
    /// costs no Wine process. Takes effect for processes started afterwards; a
    /// Steam client already running in the old mode keeps it until it restarts.
    @MainActor
    static func nativeResolutionDocument(
        bottle: Bottle,
        gameExecutables: [String] = [],
        resolvedExecutables: [String]? = nil,
        fasterExecutables: Set<String> = [],
        sharpExecutables: Set<String> = []
    ) -> String {
        let retina = WineRegistryFile.readValue(
            bottleURL: bottle.url, key: #"HKCU\Software\Wine\Mac Driver"#, valueName: "RetinaMode"
        )
        let dpi = WineRegistryFile.readValue(
            bottleURL: bottle.url, key: #"HKCU\Control Panel\Desktop"#, valueName: "LogPixels"
        )
        guard bottle.settings.nativeResolution else {
            // Off: undo what turning it on set (both values together, so a
            // Retina mode chosen by hand under Advanced stays).
            guard retina?.lowercased() == "y", dpi?.lowercased() == nativeResolutionDPI else { return "" }
            return """
            [HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]
            "RetinaMode"="n"

            [HKEY_CURRENT_USER\\Control Panel\\Desktop]
            "LogPixels"=dword:00000060


            """
        }
        var document = ""

        if retina?.lowercased() != "y" || dpi?.lowercased() != nativeResolutionDPI {
            document += """
            [HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]
            "RetinaMode"="y"

            [HKEY_CURRENT_USER\\Control Panel\\Desktop]
            "LogPixels"=\(nativeResolutionDPI)


            """
        }

        let executables = resolvedExecutables ?? dpiAwareExecutables(bottle: bottle, gameExecutables: gameExecutables)
        let current = executionOptionsDPIAwareness(bottleURL: bottle.url)
        for (exe, awareness) in dpiAwareness(
            bottle: bottle,
            resolvedExecutables: executables,
            fasterExecutables: fasterExecutables,
            sharpExecutables: sharpExecutables
        ) {
            let value = String(format: "dword:%08x", awareness)
            for key in executionOptionsKeys where current[(key + "\\" + exe).lowercased()] != value {
                document += executionOptionsEntry(key: key, exe: exe, value: value)
            }
        }
        return document
    }

    /// Each executable's `dpiAwareness` under the execution options keys, as
    /// `system.reg` holds it, keyed by the lower-cased key path and executable.
    static func executionOptionsDPIAwareness(bottleURL: URL) -> [String: String] {
        guard let snap = WineRegistryFile.snapshot(bottleURL: bottleURL, hiveFileName: "system.reg") else {
            return [:]
        }
        let prefixes = executionOptionsKeys.map { $0.lowercased() + "\\" }
        var values: [String: String] = [:]
        for section in snap.sectionKeys {
            guard prefixes.contains(where: { section.hasPrefix($0) }),
                  let awareness = snap.readValue(subkeyLowercased: section, valueName: "dpiAwareness")
            else { continue }
            values[section] = awareness.lowercased()
        }
        return values
    }

    private static func executionOptionsEntry(key: String, exe: String, value: String) -> String {
        "[HKEY_LOCAL_MACHINE\\\(key)\\\(exe)]\n\"dpiAwareness\"=\(value)\n\n"
    }

    /// Each game executable's `dpiAwareness`: 2 (per-monitor aware) to get
    /// every pixel, or 0 for a game set to Faster, which Wine then draws at
    /// the 96 DPI size and stretches, so the game renders a quarter of the
    /// pixels. Written explicitly rather than deleted, so a switch back from
    /// Sharp takes effect without clearing the key.
    @MainActor
    static func dpiAwareness(
        bottle: Bottle,
        gameExecutables: [String] = [],
        resolvedExecutables: [String]? = nil,
        fasterExecutables: Set<String> = [],
        sharpExecutables: Set<String> = []
    ) -> [(exe: String, awareness: Int)] {
        let faster = bottle.settings.fasterSteamApps
        let installedGames = SteamLibrary.enumerate(bottleURL: bottle.url)
        var resolvedFasterExes = Set(fasterExecutables.map { $0.lowercased() })
        let resolvedSharpExes = Set(sharpExecutables.map { $0.lowercased() })
        for game in installedGames {
            let userOverrides = SteamLauncher.userOverrides(forInstallURL: game.installURL, bottle: bottle)
            let explicitUserChoice = userOverrides?.fasterMode
            let isBottleFaster = faster.contains(game.appId)
            let plan = LaunchResolver.plan(
                steamAppId: game.appId,
                userOverrides: userOverrides
            )
            let planFaster = plan.overrides.fasterMode == true
            let shouldUseFaster = explicitUserChoice ?? (isBottleFaster || planFaster)
            // When DXMT handles Faster mode via DXMT_METALFX_SPATIAL_SWAPCHAIN (67%-75% scale),
            // keep the executable DPI-aware (2) so Wine does not stack 96 DPI 50% downscaling on top.
            let resolvedBackend = plan.overrides.graphicsBackend ?? bottle.settings.graphicsBackend
            let metalFXEnabled = plan.overrides.metalFX ?? bottle.settings.metalFX
            let handledByDXMTSpatial = metalFXEnabled
                && (resolvedBackend == .dxmt || resolvedBackend == .dxmtD3D12)
            if shouldUseFaster, !handledByDXMTSpatial {
                let exes = SteamLibrary.executableURLs(under: game.installURL)
                    .map { $0.lastPathComponent.lowercased() }
                resolvedFasterExes.formUnion(exes)
            }
        }
        resolvedFasterExes.subtract(resolvedSharpExes)
        let executables = resolvedExecutables ?? dpiAwareExecutables(bottle: bottle, gameExecutables: gameExecutables)
        return executables.map { exe in
            (exe, resolvedFasterExes.contains(exe.lowercased()) ? 0 : 2)
        }
    }

    /// The executables that should get every pixel: the launch's games and
    /// every installed Steam game's, never Steam's own.
    @MainActor
    static func dpiAwareExecutables(bottle: Bottle, gameExecutables: [String]) -> [String] {
        let library = SteamLibrary.enumerate(bottleURL: bottle.url).flatMap { game in
            SteamLibrary.executableURLs(under: game.installURL).map(\.lastPathComponent)
        }
        let steamOwn: Set = ["steam.exe", "steamwebhelper.exe", "steamservice.exe", "steamerrorreporter.exe"]
        var seen = Set<String>()
        return (gameExecutables + library).filter { name in
            let lower = name.lowercased()
            guard lower.hasSuffix(".exe"), !steamOwn.contains(lower), !lower.contains("\\"),
                  !lower.contains("["), !lower.contains("]"), !lower.contains("\n"),
                  !lower.contains("\r")
            else { return false }
            return seen.insert(lower).inserted
        }
    }

    /// Turns Steam's GPU-drawn web views back on after Steam turned them off.
    ///
    /// When Steam's GPU process crashes it switches itself to software
    /// rendering and saves that, and software rendering presents nothing under
    /// Wine's mac driver: every later start is a black window. Set back here,
    /// it takes effect at the client's next start.
    static func steamGPURecovery(bottle: Bottle) -> String {
        let value = WineRegistryFile.readValue(
            bottleURL: bottle.url, key: #"HKCU\Software\Valve\Steam"#, valueName: "GPUAccelWebViewsV3"
        )
        guard value?.lowercased() == "dword:00000000" else { return "" }
        nativeResolutionLogger.info("Steam had switched to software rendering; turning GPU web views back on")
        return "[HKEY_CURRENT_USER\\Software\\Valve\\Steam]\n\"GPUAccelWebViewsV3\"=dword:00000001\n\n"
    }

    /// Turns off Steam's smooth scrolling in web views, unless someone chose.
    ///
    /// With it on, Chromium animates every wheel step for a moment before the
    /// page settles, which on top of macOS's own scrolling reads as lag; games
    /// see the wheel directly. Only an unset value is written, so turning it
    /// back on in Steam's Interface settings sticks. Steam reads it at start.
    static func steamSmoothScrollDefault(bottle: Bottle) -> String {
        let value = WineRegistryFile.readValue(
            bottleURL: bottle.url, key: #"HKCU\Software\Valve\Steam"#, valueName: "SmoothScrollWebViews"
        )
        guard value == nil else { return "" }
        return "[HKEY_CURRENT_USER\\Software\\Valve\\Steam]\n\"SmoothScrollWebViews\"=dword:00000000\n\n"
    }

    /// Disables Steam's hardware H264 video decode by default when unset.
    ///
    /// Windows DXVA video decode in `steamwebhelper.exe` stalls Chromium's GPU
    /// process under Wine/DXVK when browsing Store previews and hover trailers.
    /// Only an unset value is written, so explicit user changes persist.
    static func steamVideoDecodeDefault(bottle: Bottle) -> String {
        let value = WineRegistryFile.readValue(
            bottleURL: bottle.url, key: #"HKCU\Software\Valve\Steam"#, valueName: "H264HWAccel"
        )
        guard value == nil else { return "" }
        return "[HKEY_CURRENT_USER\\Software\\Valve\\Steam]\n\"H264HWAccel\"=dword:00000000\n\n"
    }

    /// Command as Ctrl, as the bottle's setting says, or an empty string.
    ///
    /// Wine sends Command as Alt unless told otherwise, so Cmd+C and Cmd+V
    /// copy and paste nothing. The toggle writes the keys when flipped; this
    /// catches a bottle made before it, or whose keys were changed by hand.
    @MainActor
    static func commandKeyDocument(bottle: Bottle) -> String {
        let value = bottle.settings.commandActsAsControl ? "Y" : "N"
        let names = ["LeftCommandIsCtrl", "RightCommandIsCtrl"]
        let stale = names.filter { name in
            let current = WineRegistryFile.readValue(
                bottleURL: bottle.url, key: #"HKCU\Software\Wine\Mac Driver"#, valueName: name
            )
            // Unset reads as off, so an unset key only needs writing to turn it on.
            return (current?.uppercased().first.map(String.init) ?? "N") != value
        }
        guard !stale.isEmpty else { return "" }
        return "[HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]\n"
            + stale.map { "\"\($0)\"=\"\(value)\"\n" }.joined() + "\n"
    }

    /// Takes Steam out of the bottle's startup programs.
    ///
    /// Steam's installer, and Steam itself on every run, lists it under `Run`,
    /// and Wine starts what is listed whenever the bottle boots: a registry
    /// import or a game's first process brought Steam up silently, outside
    /// Gmac and without the environment its launch gives it.
    static func steamAutostartRemoval(bottle: Bottle) -> String {
        let key = #"HKCU\Software\Microsoft\Windows\CurrentVersion\Run"#
        let hasSteamEntry = WineRegistryFile.valueNames(bottleURL: bottle.url, key: key)?.contains {
            $0.caseInsensitiveCompare("Steam") == .orderedSame
        } ?? false
        guard hasSteamEntry else {
            return ""
        }
        return "[HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run]\n\"Steam\"=-\n\n"
    }
}

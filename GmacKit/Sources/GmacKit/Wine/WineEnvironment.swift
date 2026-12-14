// swiftlint:disable function_body_length
//
//  WineEnvironment.swift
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

// swiftlint:disable file_length

private let envLogger = Logger(subsystem: Bundle.gmacBundleIdentifier, category: "WineEnvironment")

// swiftlint:disable cyclomatic_complexity
extension Wine {
    /// Environment variable keys controlling Wine synchronization primitives (`msync`, `esync`, `fsync`).
    public static let syncEnvironmentKeys = ["WINEMSYNC", "WINEESYNC", "WINEFSYNC"]

    /// Returns the synchronization environment variables resolved for `bottle`.
    @MainActor
    public static func syncEnvironment(for bottle: Bottle) -> [String: String] {
        let full = constructWineEnvironment(for: bottle)
        var syncEnv: [String: String] = [:]
        for key in syncEnvironmentKeys {
            if let value = full[key] {
                syncEnv[key] = value
            }
        }
        return syncEnv
    }

    /// Returns the resolved Wine environment for `bottle` with debug logging silenced for background pre-warming.
    @MainActor
    public static func prewarmEnvironment(for bottle: Bottle, disableIPv6: Bool = false) -> [String: String] {
        var env = constructWineEnvironment(for: bottle, disableIPv6: disableIPv6)
        env["WINEDEBUG"] = "-all"
        return env
    }

    /// Construct an environment merging the bottle values with the given values
    /// using EnvironmentBuilder with 8-layer resolution.
    ///
    /// Each Wine process launch resolves through this method, which populates
    /// an ``EnvironmentBuilder`` with base, platform, bottleManaged, launcherManaged,
    /// bottleUser, programUser, featureRuntime, and callsiteOverride layers.
    /// WINEDLLOVERRIDES is composed per-DLL via ``DLLOverrideResolver``.
    ///
    /// Invalid environment variable keys (those not matching `[A-Za-z_][A-Za-z0-9_]*`)
    /// are filtered out with a debug log message, as macOS silently ignores them.
    ///
    /// - Parameters:
    ///   - bottle: The bottle whose settings configure the environment.
    ///   - environment: Caller-provided environment variables (typically from `Program.generateEnvironment()`).
    ///   - programOverrides: Optional per-program setting overrides. `nil` fields inherit from bottle.
    ///   - recommendedBackend: What `.recommended` resolves to, for the bottle and
    ///     for a program set to it. Defaults to `nil`, which asks
    ///     ``GraphicsBackendResolver`` about the installed runtime.
    ///   - builtinD3D12IsD3DMetal: Whether the runtime's builtin `d3d12` is
    ///     D3DMetal's, which decides whether the DXVK and DXMT presets turn it
    ///     off. Defaults to whether the GPTK payload is deployed, read once so
    ///     every layer of this launch agrees.
    ///   - disableIPv6: Whether to inject the Wine IPv6 interposition shim into
    ///     `DYLD_INSERT_LIBRARIES` for processes started with this environment.
    ///   - ipv6ShimURL: Optional override for the shim path; defaults to ``WineIPv6Shim/libraryURL(...)``.
    /// - Returns: The fully resolved environment dictionary for passing to a Wine process.
    @MainActor
    public static func constructWineEnvironment(
        for bottle: Bottle,
        environment: [String: String] = [:],
        programOverrides: ProgramOverrides? = nil,
        programSettings: ProgramSettings? = nil,
        gameProfileEnvironment: [String: String] = [:],
        recommendedBackend: GraphicsBackend? = nil,
        builtinD3D12IsD3DMetal: Bool = GPTKImporter.isDeployed(),
        disableIPv6: Bool = false,
        ipv6ShimURL: URL? = nil
    ) -> [String: String] {
        var builder = EnvironmentBuilder()
        var dllResolver = DLLOverrideResolver(managed: [], bottleCustom: [], programCustom: [])

        // Layer 1: Base -- WINEPREFIX, default WINEDEBUG, GST_DEBUG
        builder.set("WINEPREFIX", bottle.url.path, layer: .base)
        builder.set("WINEDEBUG", "fixme-all", layer: .base)
        builder.set("GST_DEBUG", "1", layer: .base)
        // MoltenVK logs every pipeline at info level, which costs frames in
        // Vulkan games; errors are all a game needs. Async submits keep the
        // render thread from waiting on Metal, concurrent compilation uses all
        // CPU cores to reduce shader stutter, and a lost device is resumed
        // rather than ending the game.
        builder.set("MVK_CONFIG_LOG_LEVEL", "1", layer: .base)
        builder.set("MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS", "0", layer: .base)
        builder.set("MVK_CONFIG_SHOULD_MAXIMIZE_CONCURRENT_COMPILATION", "1", layer: .base)
        builder.set("MVK_CONFIG_USE_COMMAND_POOLING", "1", layer: .base)
        builder.set("MVK_CONFIG_PERFORMANCE_TRACKING", "0", layer: .base)
        builder.set("MVK_CONFIG_RESUME_LOST_DEVICE", "1", layer: .base)
        builder.set("MTL_SHADER_VALIDATION", "0", layer: .base)
        builder.set("DXVK_LOG_LEVEL", "error", layer: .base)
        builder.set("DXMT_LOG_LEVEL", "error", layer: .base)

        // Layer 2: Platform -- macOS compatibility fixes
        // Apply fixes from the MacOSCompatibilityFixes registry with reason strings.
        // applyMacOSCompatibilityFixes() is still called for the conditional WINEESYNC logic.
        for fix in MacOSCompatibilityFixes.activeFixes() {
            builder.set(fix.key, fix.value, layer: .platform, reason: fix.reason)
        }
        // Forward host timezone so games that read system time/date behave correctly.
        // macOS does not export TZ by default; without this, Wine sees UTC.
        if ProcessInfo.processInfo.environment["TZ"] == nil {
            builder.set(
                "TZ", TimeZone.current.identifier, layer: .platform,
                reason: "Host timezone forwarding"
            )
        }
        // Handle conditional WINEESYNC (depends on existing environment state)
        var platformConditional: [String: String] = [:]
        applyMacOSCompatibilityFixes(to: &platformConditional)
        if let esync = platformConditional["WINEESYNC"] {
            builder.set(
                "WINEESYNC", esync, layer: .platform,
                reason: "Fallback sync mode for macOS 15.4+ (esync/msync not otherwise set)"
            )
        }

        // Layer 3: Bottle managed -- settings-derived env vars (DXVK, sync, Metal, perf)
        let managedOverrides = bottle.settings.populateBottleManagedLayer(
            builder: &builder, resolvedBackend: recommendedBackend,
            builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal
        )
        dllResolver.managed.append(contentsOf: managedOverrides)

        // DXVK reads its config from DXVK_CONFIG_FILE or the process working
        // directory, and the working directory of a launch is never the bottle
        // root the config editor writes to, so without this line the file is
        // decoration. Z: maps the host filesystem and DXVK's PE build accepts
        // forward slashes.
        let dxvkConf = bottle.url.appending(path: "dxvk.conf")
        if FileManager.default.fileExists(atPath: dxvkConf.path(percentEncoded: false)) {
            builder.set(
                "DXVK_CONFIG_FILE", "Z:\(dxvkConf.path(percentEncoded: false))",
                layer: .bottleManaged, reason: "dxvk.conf present in the bottle"
            )
        } else if bottle.settings.detectedLauncher != nil
            || SteamLibrary.detectInstall(bottleURL: bottle.url) != nil,
            let steamDXVKConf = ensureSteamDXVKConfigFile() {
            builder.set(
                "DXVK_CONFIG_FILE", "Z:\(steamDXVKConf.path(percentEncoded: false))",
                layer: .bottleManaged, reason: "Managed DXVK frame latency tuning for Chromium launcher webviews"
            )
        }
        if bottle.settings.shaderCacheEnabled {
            let dxvkCacheDir = dxvkStateCacheDirectory(for: bottle)
            builder.set(
                "DXVK_STATE_CACHE_PATH", "Z:\(dxvkCacheDir.path(percentEncoded: false))",
                layer: .bottleManaged, reason: "Persistent per-bottle DXVK shader cache"
            )
        }

        // Layer 4: Launcher managed -- launcher compatibility overrides
        let launcherOverrides = bottle.settings.populateLauncherManagedLayer(
            builder: &builder, builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal
        )
        dllResolver.managed.append(contentsOf: launcherOverrides)

        // Input compatibility (bottleManaged layer -- input settings are bottle-managed toggles)
        bottle.settings.populateInputCompatibilityLayer(builder: &builder)

        // Layer 5: Game profile -- GameDB variant environment for this launch.
        // Beats bottle/launcher defaults, loses to anything the user set.
        for (key, value) in gameProfileEnvironment {
            if isValidEnvKey(key) {
                builder.set(key, value, layer: .gameProfile, reason: "GameDB profile")
            } else {
                envLogger.debug("Skipping invalid game profile key '\(key)' in constructWineEnvironment")
            }
        }

        // Layer 6: Bottle user -- custom or GameDB-applied bottle environment variables
        for (key, value) in bottle.settings.environmentVariables {
            if isValidEnvKey(key) {
                builder.set(key, value, layer: .bottleUser, reason: "Bottle custom environment")
            } else {
                envLogger.debug("Skipping invalid bottle environment key '\(key)' in constructWineEnvironment")
            }
        }

        // Layer 7: Program user (caller-provided environment dict, typically from Program.generateEnvironment())
        if !environment.isEmpty {
            for (key, value) in environment {
                if isValidEnvKey(key) {
                    builder.set(key, value, layer: .programUser)
                } else {
                    envLogger.debug("Skipping invalid environment key '\(key)' in constructWineEnvironment")
                }
            }
        }

        // Apply per-program overrides to the programUser layer
        if let overrides = programOverrides {
            applyProgramOverrides(
                overrides,
                bottleBackend: bottle.settings.graphicsBackend,
                bottleMetalFX: bottle.settings.metalFX,
                frameGeneration: bottle.settings.frameGeneration,
                recommendedBackend: recommendedBackend,
                builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal,
                builder: &builder,
                dllResolver: &dllResolver
            )
        }

        // Layer 8: featureRuntime -- diagnostic WINEDEBUG preset override
        if let preset = programSettings?.activeWineDebugPreset, preset != .normal {
            builder.set("WINEDEBUG", preset.winedebugValue, layer: .featureRuntime)
        }

        // Layer 9: callsiteOverride is left empty (populated by direct callers)

        // Collect bottle custom DLL overrides for the resolver
        dllResolver.bottleCustom = bottle.settings.dllOverrides

        // Resolve the builder and capture provenance for launch logging
        let (resolved, provenance) = builder.resolve()
        var result = resolved
        let effectiveShaderCache = programOverrides?.shaderCacheEnabled ?? bottle.settings.shaderCacheEnabled
        let programUsesDXMT = programOverrides?.graphicsBackend == .dxmt
            || programOverrides?.graphicsBackend == .dxmtD3D12
        if effectiveShaderCache {
            if result["DXVK_STATE_CACHE_PATH"] == nil {
                let dxvkCacheDir = dxvkStateCacheDirectory(for: bottle)
                result["DXVK_STATE_CACHE_PATH"] = "Z:\(dxvkCacheDir.path(percentEncoded: false))"
            }
            if result["DXMT_SHADER_CACHE_PATH"] == nil {
                // DXMT's ShaderCache, BinaryArchive, and Metal framework cache require a POSIX path starting with '/'.
                // Populate unconditionally when caching is enabled so launcher child processes using GmacD3D12 or DXMT
                // inherit the bottle cache directory even when the bottle default backend is D3DMetal.
                let dxmtCacheDir = dxmtShaderCacheDirectory(for: bottle)
                result["DXMT_SHADER_CACHE_PATH"] = dxmtCacheDir.path(percentEncoded: false)
            }
            if programOverrides?.graphicsBackend == .dxvk, result["DXVK_STATE_CACHE"] == nil {
                result["DXVK_STATE_CACHE"] = "1"
            }
        } else {
            result.removeValue(forKey: "DXVK_STATE_CACHE_PATH")
            result.removeValue(forKey: "DXMT_SHADER_CACHE_PATH")
        }
        if effectiveShaderCache, result["DXMT_SHADER_CACHE"] == "1" || programUsesDXMT {
            if result["DXMT_SHADER_CACHE"] == nil || programOverrides?.shaderCacheEnabled == true {
                result["DXMT_SHADER_CACHE"] = "1"
            }
        }

        // Compose WINEDLLOVERRIDES from DLLOverrideResolver (outside the builder)
        let (overrideString, _) = dllResolver.resolve()
        if !overrideString.isEmpty {
            result["WINEDLLOVERRIDES"] = overrideString
        }

        if disableIPv6 {
            WineIPv6Shim.apply(to: &result, shimURL: ipv6ShimURL ?? WineIPv6Shim.libraryURL())
        }

        // Launch logging: safe summary of bottle, active layers, and whitelisted keys
        logLaunchSummary(bottleName: bottle.settings.name, provenance: provenance, environment: result)

        return result
    }

    /// Builtin-mode reset entries for every DLL any translation layer may have
    /// overridden — the union of the DXVK and DXMT presets. Used when a
    /// program-level backend override selects a builtin-backed path
    /// (D3DMetal/wined3d) and must neutralize whatever the bottle enabled.
    ///
    /// Built from the same runtime state as the presets it undoes, so `d3d12`
    /// is only reset where a preset could have turned it off.
    static func translationDLLResetEntries(builtinD3D12IsD3DMetal: Bool) -> [DLLOverrideEntry] {
        let presets = DLLOverrideResolver.dxvkPreset(builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal)
            + DLLOverrideResolver.dxmtPreset(builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal)
        return Set(presets.map(\.dllName)).sorted().map { DLLOverrideEntry(dllName: $0, mode: .builtin) }
    }

    /// Applies per-program overrides to the programUser layer of the builder.
    ///
    /// Each non-nil field in the overrides sets the corresponding environment variable(s)
    /// in the ``EnvironmentLayer/programUser`` layer, which has higher priority than
    /// bottleManaged and launcherManaged layers.
    ///
    /// `builtinD3D12IsD3DMetal` says whether the runtime's builtin `d3d12` is
    /// D3DMetal's, which decides whether the DXVK and DXMT presets turn it off
    /// and whether the reset union puts it back. Defaults to whether the GPTK
    /// payload is deployed. `recommendedBackend` is what a program set to
    /// `.recommended` gets; `nil` asks ``GraphicsBackendResolver``.
    static func applyProgramOverrides(
        _ overrides: ProgramOverrides,
        bottleBackend: GraphicsBackend = .recommended,
        bottleMetalFX: Bool = true,
        frameGeneration: Bool = false,
        recommendedBackend: GraphicsBackend? = nil,
        builtinD3D12IsD3DMetal: Bool = GPTKImporter.isDeployed(),
        gpuTier: AppleSiliconGPUTier = GPUDetection.detectHostGPUTier(),
        builder: inout EnvironmentBuilder,
        dllResolver: inout DLLOverrideResolver
    ) {
        let dxvkPreset = DLLOverrideResolver.dxvkPreset(builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal)
        let dxmtPreset = DLLOverrideResolver.dxmtPreset(builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal)
        let translationReset = translationDLLResetEntries(builtinD3D12IsD3DMetal: builtinD3D12IsD3DMetal)

        // Graphics backend override: replaces bottle-level backend entirely
        if let backend = overrides.graphicsBackend {
            let resolved = if backend == .recommended {
                recommendedBackend ?? GraphicsBackendResolver.resolve()
            } else {
                backend
            }
            switch resolved {
            case .dxmtD3D12 where GmacD3D12.isAvailable():
                // D3DMetal's environment, so falling back to its builtins on a
                // missing file still works, with Gmac's d3d12 and dxgi on top.
                dllResolver.programCustom.append(contentsOf: translationReset)
                dllResolver.programCustom.append(contentsOf: DLLOverrideResolver.dxmtD3D12Preset())
                builder.remove("DXVK_HUD", layer: .programUser)
                builder.remove("DXVK_ASYNC", layer: .programUser)
                builder.remove("WINED3DMETAL", layer: .programUser)

            case .d3dMetal, .recommended, .dxmtD3D12:
                // Undo any bottle-level DXVK/DXMT by overriding DLLs to builtin
                dllResolver.programCustom.append(contentsOf: translationReset)
                // Remove DXVK and wined3d env vars at program layer
                builder.remove("DXVK_HUD", layer: .programUser)
                builder.remove("DXVK_ASYNC", layer: .programUser)
                builder.remove("WINED3DMETAL", layer: .programUser)
                // One program on D3DMetal inside a bottle running something else
                // still has to claim scheduling itself; see the bottle layer.
                // Gated on the same setting, or turning frame generation off
                // would leave this one route still open.
                if frameGeneration {
                    builder.set("CX_ACTIVE_GRAPHICS_BACKEND", "d3dmetal", layer: .programUser)
                }

            case .dxvk:
                // Enable DXVK DLLs at program level
                dllResolver.programCustom.append(contentsOf: dxvkPreset)
                builder.remove("WINED3DMETAL", layer: .programUser)
                // CX_ACTIVE_GRAPHICS_BACKEND deliberately survives. It selects no
                // backend: win32u is the only thing in the runtime that reads it,
                // and all it does is answer KMTQAITYPE_WDDM_2_7_CAPS. Stripping it
                // here starved every child of a DXVK-steered launcher, because
                // Steam runs its games on D3DMetal (DXVK has no d3d12) while they
                // inherit Steam's environment, and Streamline then refuses DLSS
                // frame generation. D3DM_ENABLE_METALFX and D3DM_MTL4 already
                // survive this branch for the same reason.

            case .dxmt:
                // Reset the full translation-DLL union to builtin first so a DXVK
                // bottle's d3d9 (which DXMT's preset doesn't touch, and whose
                // native copy enableDXVK left in the prefix) is neutralized, then
                // layer DXMT's preset on top — last-append-wins restores n,b for
                // the DXMT trio and b for winemetal. DXVK/wined3d env must not leak.
                dllResolver.programCustom.append(contentsOf: translationReset)
                dllResolver.programCustom.append(contentsOf: dxmtPreset)
                builder.remove("DXVK_HUD", layer: .programUser)
                builder.remove("DXVK_ASYNC", layer: .programUser)
                builder.remove("WINED3DMETAL", layer: .programUser)
                // Survives for the reason given under .dxvk: DXMT translates d3d11
                // only, so d3d12 is still D3DMetal here.

            case .wined3d:
                // Force wined3d: disable D3DMetal + undo DXVK/DXMT DLLs
                builder.set("WINED3DMETAL", "0", layer: .programUser)
                // The one branch that really has no D3DMetal behind it, so the
                // capability claim would be a lie.
                builder.remove("CX_ACTIVE_GRAPHICS_BACKEND", layer: .programUser)
                dllResolver.programCustom.append(contentsOf: translationReset)
            }
        }

        // Legacy DXVK override: only honored when no explicit backend override is
        // present. The override UI historically wrote `dxvk` alongside
        // `graphicsBackend`, and since program-custom resolution is last-append-wins
        // the stale flag would silently clobber the explicit backend choice
        // (re-enabling DXVK under a D3DMetal override, or disabling DXMT).
        if let dxvk = overrides.dxvk, overrides.graphicsBackend == nil {
            if dxvk {
                // Program forces DXVK on -- add DXVK preset to program custom DLLs
                dllResolver.programCustom.append(contentsOf: dxvkPreset)
            } else {
                // Program forces DXVK off -- override each DXVK DLL to builtin
                for entry in dxvkPreset {
                    dllResolver.programCustom.append(
                        DLLOverrideEntry(dllName: entry.dllName, mode: .builtin)
                    )
                }
            }
        }

        // DXVK HUD override
        if let dxvkHud = overrides.dxvkHud {
            switch dxvkHud {
            case .full:
                builder.set("DXVK_HUD", "full", layer: .programUser)
            case .partial:
                builder.set("DXVK_HUD", "devinfo,fps,frametimes", layer: .programUser)
            case .fps:
                builder.set("DXVK_HUD", "fps", layer: .programUser)
            case .off:
                builder.remove("DXVK_HUD", layer: .programUser)
            }
        }

        // DXVK async override
        if let dxvkAsync = overrides.dxvkAsync {
            builder.set("DXVK_ASYNC", dxvkAsync ? "1" : "0", layer: .programUser)
        }

        // Enhanced sync override
        if let enhancedSync = overrides.enhancedSync {
            switch enhancedSync {
            case .none:
                if MacOSVersion.current < .sequoia15_4 {
                    builder.remove("WINEESYNC", layer: .programUser)
                    builder.remove("WINEMSYNC", layer: .programUser)
                } else {
                    // On 15.4+ ESYNC is required for stability
                    builder.set("WINEESYNC", "1", layer: .programUser)
                    builder.remove("WINEMSYNC", layer: .programUser)
                }
            case .esync:
                builder.set("WINEESYNC", "1", layer: .programUser)
                builder.remove("WINEMSYNC", layer: .programUser)
            case .msync:
                builder.set("WINEMSYNC", "1", layer: .programUser)
                builder.set("WINEESYNC", "1", layer: .programUser)
            }
        }

        // Metal 4 override. `D3DMDevice::MTL4OptionEnabled` only takes that path
        // for D3D12 devices, so a D3D12 title whose renderer wedges on a fence
        // the Metal 4 submission path never signals has to be able to drop back
        // without the rest of the bottle losing it.
        if let metal4Enabled = overrides.metal4Enabled {
            if metal4Enabled {
                builder.set("D3DM_MTL4", "1", layer: .programUser)
            } else {
                builder.remove("D3DM_MTL4", layer: .programUser)
            }
        }

        // MetalFX upscaling override.
        if let metalFX = overrides.metalFX {
            if metalFX {
                builder.set("D3DM_ENABLE_METALFX", "1", layer: .programUser)
            } else {
                builder.remove("D3DM_ENABLE_METALFX", layer: .programUser)
            }
        }

        // Rosetta 2 AVX advertisement override.
        if let avxEnabled = overrides.avxEnabled {
            if avxEnabled {
                builder.set("ROSETTA_ADVERTISE_AVX", "1", layer: .programUser)
            } else {
                builder.remove("ROSETTA_ADVERTISE_AVX", layer: .programUser)
            }
        }

        // DXMT MetalFX spatial swapchain (67%-75% internal scale) and DLSS-to-MetalFX
        // nvngx extension activation on DXMT (D3D11) and GmacD3D12 (D3D12).
        let rawBackend = overrides.graphicsBackend ?? bottleBackend
        let effectiveOverrideBackend = rawBackend == .recommended
            ? (recommendedBackend ?? GraphicsBackendResolver.resolve())
            : rawBackend
        let effectiveMetalFX = overrides.metalFX ?? bottleMetalFX
        let fasterPolicy = FasterModePolicy.resolve(
            gpuTier: gpuTier,
            backend: effectiveOverrideBackend,
            metalFXEnabled: effectiveMetalFX,
            explicitFasterMode: overrides.fasterMode
        )
        if fasterPolicy.useDXMTSpatialSwapchain {
            builder.set("DXMT_METALFX_SPATIAL_SWAPCHAIN", "1", layer: .programUser)
            builder.set("DXMT_METALFX_SPATIAL_FACTOR", fasterPolicy.scaleFactorString, layer: .programUser)
            builder.set("DXMT_METALFX_SHARPNESS", fasterPolicy.sharpnessString, layer: .programUser)
        }
        if fasterPolicy.enableDXMTNVExt {
            builder.set("DXMT_ENABLE_NVEXT", "1", layer: .programUser)
            if effectiveOverrideBackend == .dxmtD3D12 {
                dllResolver.programCustom.append(DLLOverrideEntry(dllName: "nvngx", mode: .nativeThenBuiltin))
                dllResolver.programCustom.append(DLLOverrideEntry(dllName: "nvapi64", mode: .nativeThenBuiltin))
            }
        }

        // Shader cache override, on the variables DXVK and DXMT actually read.
        if let shaderCache = overrides.shaderCacheEnabled {
            if !shaderCache {
                builder.set("DXVK_STATE_CACHE", "0", layer: .programUser)
                builder.set("DXMT_SHADER_CACHE", "0", layer: .programUser)
            } else {
                builder.remove("DXVK_STATE_CACHE", layer: .programUser)
                builder.remove("DXMT_SHADER_CACHE", layer: .programUser)
            }
        }

        // Input override: controller compatibility SDL hints at program level
        if let controllerCompat = overrides.controllerCompatibilityMode {
            // When compat mode is overridden, control whether SDL hints are applied
            if controllerCompat {
                if let disableHIDAPI = overrides.disableHIDAPI, disableHIDAPI {
                    builder.set("SDL_JOYSTICK_HIDAPI", "0", layer: .programUser)
                }
                if let allowBG = overrides.allowBackgroundEvents, allowBG {
                    builder.set("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", "1", layer: .programUser)
                }
                let mapping = overrides.disableControllerMapping ?? false
                let labels = overrides.useButtonLabels ?? false
                if mapping || labels {
                    builder.set("SDL_GAMECONTROLLER_USE_BUTTON_LABELS", "1", layer: .programUser)
                } else {
                    builder.set("SDL_GAMECONTROLLER_USE_BUTTON_LABELS", "0", layer: .programUser)
                }
            } else {
                // Program overrides compat mode off: remove all SDL hints
                builder.remove("SDL_JOYSTICK_HIDAPI", layer: .programUser)
                builder.remove("SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS", layer: .programUser)
                builder.remove("SDL_GAMECONTROLLER_USE_BUTTON_LABELS", layer: .programUser)
            }
        }

        // Program-specific DLL overrides (structured entries)
        if let dllOverrides = overrides.dllOverrides {
            dllResolver.programCustom.append(contentsOf: dllOverrides)
        }
    }

    /// Logs a safe launch summary at info level.
    ///
    /// Only logs the bottle name, active layers, and whitelisted non-sensitive keys.
    /// Does NOT log full environment dict, WINEPREFIX paths, or user-set custom env vars.
    private static func logLaunchSummary(
        bottleName: String,
        provenance: EnvironmentProvenance,
        environment: [String: String]
    ) {
        let layerNames = provenance.activeLayers.sorted().map { layer -> String in
            switch layer {
            case .base: "base"
            case .platform: "platform"
            case .bottleManaged: "bottleManaged"
            case .launcherManaged: "launcherManaged"
            case .gameProfile: "gameProfile"
            case .bottleUser: "bottleUser"
            case .programUser: "programUser"
            case .featureRuntime: "featureRuntime"
            case .callsiteOverride: "callsiteOverride"
            }
        }

        // Non-sensitive keys allowed in the launch summary
        let allowedKeys = [
            "DXVK_ASYNC", "DXVK_HUD", "WINEESYNC", "WINEMSYNC",
            "D3DM_MTL4", "D3DM_ENABLE_METALFX", "DXMT_METALFX_SPATIAL_SWAPCHAIN",
            "DXMT_METALFX_SPATIAL_FACTOR", "DXMT_METALFX_SHARPNESS", "DXMT_ENABLE_NVEXT",
            "ROSETTA_ADVERTISE_AVX", "MTL_HUD_ENABLED", "WINED3DMETAL"
        ]
        let safeEntries = allowedKeys.compactMap { key -> String? in
            guard let value = environment[key] else { return nil }
            return "\(key)=\(value)"
        }

        let safeValues = safeEntries.isEmpty ? "defaults" : safeEntries.joined(separator: ", ")
        envLogger.info(
            "Launch: bottle=\(bottleName), layers=[\(layerNames.joined(separator: ","))], \(safeValues)"
        )
    }

    /// Persistent per-bottle directory for shader cache files scoped by translation backend.
    private static func shaderCacheDirectory(for bottle: Bottle, backendFolder: String) -> URL {
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return cachesRoot
            .appending(path: Bundle.gmacBundleIdentifier)
            .appending(path: "ShaderCache")
            .appending(path: bottle.url.lastPathComponent)
            .appending(path: backendFolder)
    }

    /// Persistent per-bottle directory for DXVK state cache files.
    static func dxvkStateCacheDirectory(for bottle: Bottle) -> URL {
        shaderCacheDirectory(for: bottle, backendFolder: "dxvk")
    }

    /// Persistent per-bottle directory for DXMT compiled Metal shader cache files.
    static func dxmtShaderCacheDirectory(for bottle: Bottle) -> URL {
        shaderCacheDirectory(for: bottle, backendFolder: "dxmt")
    }

    private static let managedLauncherDXVKDirectives = [
        "dxgi.syncInterval = 0",
        "dxgi.numBackBuffers = 3",
        "d3d11.cachedDynamicResources = a",
        "d3d11.relaxedBarriers = True",
        "dxvk.enableAsync = True"
    ]

    private static let managedLauncherDXVKExecutables = [
        "steamwebhelper.exe",
        "EpicWebHelper.exe",
        "SocialClubHelper.exe",
        "Battle.net Helper.exe",
        "EADesktop.exe"
    ]

    private static let managedSteamDXVKConfig: String = managedLauncherDXVKExecutables
        .map { (["[\($0)]"] + managedLauncherDXVKDirectives).joined(separator: "\n") }
        .joined(separator: "\n\n") + "\n"

    /// Writes a managed fallback `dxvk.conf` scoped solely to known Chromium launcher
    /// webview processes when a bottle has no custom `dxvk.conf`, reducing frame queue lag
    /// without affecting any game executable.
    static func ensureSteamDXVKConfigFile() -> URL? {
        let fileManager = FileManager.default
        let cachesRoot = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let appCacheDir = cachesRoot.appending(path: Bundle.gmacBundleIdentifier)
        let configURL = appCacheDir.appending(path: "steamwebhelper-dxvk.conf")
        let expectedData = Data(managedSteamDXVKConfig.utf8)
        if let existing = try? Data(contentsOf: configURL), existing == expectedData {
            return configURL
        }
        try? fileManager.createDirectory(at: appCacheDir, withIntermediateDirectories: true)
        do {
            try expectedData.write(to: configURL, options: .atomic)
            return configURL
        } catch {
            return nil
        }
    }
}

// swiftlint:enable cyclomatic_complexity
// swiftlint:enable function_body_length

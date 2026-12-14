//
//  GPUDetection.swift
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
import IOKit
import Metal

/// Apple Silicon GPU performance tier used to tune MetalFX Faster mode defaults.
public enum AppleSiliconGPUTier: String, Codable, Equatable, Sendable {
    /// Entry-level Apple Silicon (for example, M1/M2/M3/M4 with 7 to 10 GPU cores).
    case base
    /// Mid-tier Apple Silicon (for example, Pro chips with 12 to 20 GPU cores).
    case pro
    /// High-end Apple Silicon (for example, Max and Ultra chips with 24+ GPU cores).
    case maxOrUltra

    /// Default MetalFX spatial scale factor when Faster mode is active on DXMT.
    ///
    /// Base chips render internally at 67% linear resolution (1.5x upscale) and
    /// Pro/Max/Ultra chips render at 75% linear resolution (1.333x upscale).
    public var defaultSpatialScaleFactor: Double {
        switch self {
        case .base:
            1.5
        case .pro, .maxOrUltra:
            1.333
        }
    }
}

/// Resolved MetalFX and Faster mode policy for a game launch.
public struct FasterModePolicy: Equatable, Sendable {
    /// Whether Faster mode resolution scaling is active for this launch.
    public let enabled: Bool
    /// Spatial upscale factor (1.333 = 75% internal scale, 1.5 = 67% internal scale).
    public let scaleFactor: Double
    /// RCAS sharpening strength (0.0 to 1.0) applied after DXMT spatial MetalFX.
    public let sharpness: Double
    /// Whether DXMT's swapchain spatial MetalFX scaler performs the upscale.
    public let useDXMTSpatialSwapchain: Bool
    /// Whether DXMT's NVIDIA extension bridge (`nvngx.dll` / `nvapi64.dll`) should activate.
    public let enableDXMTNVExt: Bool

    /// String formatted for `DXMT_METALFX_SPATIAL_FACTOR`.
    public var scaleFactorString: String {
        if abs(scaleFactor - 1.5) < 0.005 {
            return "1.50"
        }
        if abs(scaleFactor - 1.333) < 0.005 {
            return "1.333"
        }
        return String(format: "%.3f", scaleFactor)
    }

    /// String formatted for `DXMT_METALFX_SHARPNESS`.
    public var sharpnessString: String {
        String(format: "%.2f", sharpness)
    }

    /// Whether Faster mode is recommended by default for the host GPU and display.
    ///
    /// Base Apple Silicon GPUs driving 1440p or Retina displays (at least 3.69M pixels)
    /// benefit from 67% internal rendering with MetalFX upscaling.
    public static func recommendedForHost(gpuTier: AppleSiliconGPUTier, displayPixelCount: Int) -> Bool {
        gpuTier == .base && displayPixelCount >= 3_686_400
    }

    /// Resolves the MetalFX and Faster mode settings for a launch.
    public static func resolve(
        gpuTier: AppleSiliconGPUTier,
        displayPixelCount: Int = 0,
        backend: GraphicsBackend,
        metalFXEnabled: Bool,
        explicitFasterMode: Bool?,
        profileFasterMode: Bool = false,
        useHostHeuristic: Bool = false
    ) -> FasterModePolicy {
        let autoFaster = useHostHeuristic
            && recommendedForHost(gpuTier: gpuTier, displayPixelCount: displayPixelCount)
        let enabled = explicitFasterMode ?? (profileFasterMode || autoFaster)
        let isDXMTBackend = backend == .dxmt || backend == .dxmtD3D12
        let useDXMTSpatial = enabled && metalFXEnabled && isDXMTBackend
        let factor = useDXMTSpatial ? gpuTier.defaultSpatialScaleFactor : 1.0
        let sharpness = useDXMTSpatial ? 0.5 : 0.0
        let enableNVExt = metalFXEnabled && isDXMTBackend
        return FasterModePolicy(
            enabled: enabled,
            scaleFactor: factor,
            sharpness: sharpness,
            useDXMTSpatialSwapchain: useDXMTSpatial,
            enableDXMTNVExt: enableNVExt
        )
    }
}

/// GPU vendor identifiers for compatibility reporting.
///
/// These vendors are used when spoofing GPU capabilities to help launchers
/// pass compatibility checks that would otherwise fail on macOS.
public enum GPUVendor: String, Codable, CaseIterable, Sendable {
    /// NVIDIA Corporation (recommended for best compatibility)
    case nvidia = "NVIDIA"
    /// Advanced Micro Devices, Inc.
    case amd = "AMD"
    /// Intel Corporation
    case intel = "Intel"

    /// PCI vendor ID for this GPU manufacturer
    public var vendorID: String {
        switch self {
        case .nvidia:
            "0x10DE"
        case .amd:
            "0x1002"
        case .intel:
            "0x8086"
        }
    }

    /// Representative device ID for spoofing
    public var deviceID: String {
        switch self {
        case .nvidia:
            "0x2684" // RTX 4090
        case .amd:
            "0x73FF" // RX 6900 XT
        case .intel:
            "0x9BC5" // UHD Graphics 730
        }
    }

    /// Human-readable GPU model name
    public var modelName: String {
        switch self {
        case .nvidia:
            "NVIDIA GeForce RTX 4090"
        case .amd:
            "AMD Radeon RX 6900 XT"
        case .intel:
            "Intel UHD Graphics 730"
        }
    }
}

/// Utilities for GPU capability detection and spoofing.
///
/// ## Overview
///
/// Many game launchers perform GPU compatibility checks using DirectX and OpenGL
/// queries. On Apple Silicon Macs using Wine/CrossOver, these queries may return
/// incomplete or incorrect information, causing launchers to report "GPU not supported"
/// or display black screens.
///
/// This system addresses frankea/Whisky#41 by configuring environment variables that make
/// Wine report high-end GPU capabilities, allowing launchers to pass their checks.
///
/// ## Safety Note
///
/// GPU spoofing only affects capability reporting to launchers and DirectX queries.
/// It does **not** modify game memory or interfere with anti-cheat systems. The
/// actual rendering still uses Apple's Metal API through Wine's translation layer.
///
/// ## Example
///
/// ```swift
/// // Apply default Apple Silicon GPU spoofing
/// let env = GPUDetection.spoofAppleSilicon()
/// // Returns environment variables reporting high-end NVIDIA GPU
/// ```
///
/// ## Topics
///
/// ### Spoofing Methods
/// - ``spoofGPU(vendor:model:)``
/// - ``spoofAppleSilicon()``
/// - ``spoofWithVendor(_:)``
///
/// ### Vendor Configuration
/// - ``GPUVendor``
public enum GPUDetection {
    /// Configures environment to report specific GPU capabilities.
    ///
    /// This method sets environment variables that Wine and DirectX use to report
    /// GPU features. Helps launchers pass compatibility checks that would otherwise
    /// fail due to incomplete Metal driver information.
    ///
    /// The vendor and model no longer change the result. The `GPU_VENDOR_ID`,
    /// `GPU_DEVICE_ID`, `GPU_DESCRIPTION`, `GPU_MEMORY_SIZE` and
    /// `D3DM_SHADER_MODEL` keys they used to fill are read by no shipped
    /// runtime (Wine, DXVK, DXMT or D3DMetal), so they were dropped.
    ///
    /// - Parameters:
    ///   - vendor: The GPU vendor to spoof (NVIDIA, AMD, or Intel)
    ///   - model: Optional custom model name override
    /// - Returns: Dictionary of environment variables for GPU spoofing
    public static func spoofGPU(vendor: GPUVendor, model: String? = nil) -> [String: String] {
        var env: [String: String] = [:]

        // OpenGL version reporting (4.6 is modern and well-supported)
        env["MESA_GL_VERSION_OVERRIDE"] = "4.6"
        env["MESA_GLSL_VERSION_OVERRIDE"] = "460"

        // Ray tracing capability (helps with modern launcher checks)
        env["D3DM_SUPPORT_DXR"] = "1"

        return env
    }

    /// Returns GPU spoofing configuration optimized for Apple Silicon Macs.
    ///
    /// This is the recommended default for most users. Reports capabilities as
    /// a high-end NVIDIA RTX 4090 GPU, which has excellent compatibility with
    /// game launchers and passes all capability checks.
    ///
    /// - Returns: Environment variables configured for Apple Silicon compatibility
    public static func spoofAppleSilicon() -> [String: String] {
        var env = spoofGPU(vendor: .nvidia, model: "Apple M-series (as NVIDIA RTX 4090)")

        // Additional Apple Silicon optimizations
        env["MTL_HUD_ENABLED"] = "0" // Disable by default for spoofing
        env["METAL_DEVICE_WRAPPER_TYPE"] = "1"

        // Ensure Metal is properly initialized
        env["MTL_SHADER_VALIDATION"] = "0"

        return env
    }

    /// Returns GPU spoofing for a specific vendor.
    ///
    /// Use this when you need to report a specific GPU vendor for compatibility
    /// with games that have vendor-specific code paths.
    ///
    /// - Parameter vendor: The GPU vendor to emulate
    /// - Returns: Environment variables configured for the specified vendor
    public static func spoofWithVendor(_ vendor: GPUVendor) -> [String: String] {
        spoofGPU(vendor: vendor)
    }

    /// Validates that GPU spoofing environment is correctly configured.
    ///
    /// This method checks that the keys the bottle-level spoof always sets are
    /// present. `D3DM_SUPPORT_DXR` is not among them, since the bottle resolves
    /// it against its own ray tracing toggle.
    ///
    /// - Parameter environment: The environment dictionary to validate
    /// - Returns: `true` if GPU spoofing is properly configured
    public static func validateSpoofingEnvironment(_ environment: [String: String]) -> Bool {
        let requiredKeys = [
            "MESA_GL_VERSION_OVERRIDE",
            "MESA_GLSL_VERSION_OVERRIDE"
        ]

        return requiredKeys.allSatisfy { environment[$0] != nil }
    }

    /// Classifies an Apple Silicon GPU into a performance tier using device name and core count.
    public static func classifyGPUTier(gpuName: String?, gpuCoreCount: Int?) -> AppleSiliconGPUTier {
        if let name = gpuName?.lowercased() {
            if name.contains("ultra") || name.contains("max") {
                return .maxOrUltra
            }
            if name.contains("pro") {
                return .pro
            }
        }
        if let cores = gpuCoreCount {
            if cores >= 24 {
                return .maxOrUltra
            }
            if cores >= 12 {
                return .pro
            }
            return .base
        }
        return .base
    }

    /// Detects the host Mac's Apple Silicon GPU tier via Metal and IOKit.
    public static func detectHostGPUTier() -> AppleSiliconGPUTier {
        let name = MTLCreateSystemDefaultDevice()?.name
        let coreCount = queryIOKitGPUCoreCount()
        return classifyGPUTier(gpuName: name, gpuCoreCount: coreCount)
    }

    private static func queryIOKitGPUCoreCount() -> Int? {
        guard let matching = IOServiceMatching("AGXAccelerator") else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let prop = IORegistryEntryCreateCFProperty(
            service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue()
        else {
            return nil
        }
        if let number = prop as? NSNumber {
            return number.intValue
        }
        return nil
    }
}

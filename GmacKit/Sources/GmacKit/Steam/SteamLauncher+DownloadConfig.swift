//
//  SteamLauncher+DownloadConfig.swift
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

public extension SteamLauncher {
    private static let managedDownloadConfig = [
        "@nClientDownloadEnableHTTP2PlatformWindows 0",
        "@fDownloadRateImprovementToAddAnotherConnection 1.0",
        "@cMaxInitialDownloadSources 15",
        ""
    ].joined(separator: "\n")

    private static let managedDownloadConfigNoIPv6 = [
        "@nClientDownloadEnableHTTP2PlatformWindows 0",
        "@fDownloadRateImprovementToAddAnotherConnection 1.0",
        "@cMaxInitialDownloadSources 15",
        "@nClientEnableIPv6ForHTTPPlatformWindows 0",
        "@bDisableDualStackDownloads 1",
        ""
    ].joined(separator: "\n")

    /// Writes `steam_dev.cfg` to optimize CDN download throughput under Wine when absent,
    /// and updates Gmac-managed IPv6 flags without overwriting user-customized files.
    ///
    /// Disables HTTP/2 download transport (known to bottleneck under Wine/WinHTTP) and
    /// allows Steam to ramp immediately up to 15 parallel CDN connections. When
    /// `disableIPv6` is `true`, disables IPv6 HTTP transport and dual-stack downloads
    /// to avoid stalls on networks that blackhole IPv6.
    static func ensureDownloadConfig(steamRoot: URL, disableIPv6: Bool = false) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: steamRoot.path(percentEncoded: false)) else {
            return
        }
        let targetConfig = disableIPv6 ? managedDownloadConfigNoIPv6 : managedDownloadConfig
        let configURL = steamRoot.appending(path: "steam_dev.cfg")
        let configPath = configURL.path(percentEncoded: false)
        if !fileManager.fileExists(atPath: configPath) {
            try? Data(targetConfig.utf8).write(to: configURL, options: .atomic)
            return
        }
        guard let existing = try? String(contentsOf: configURL, encoding: .utf8),
              existing == managedDownloadConfig || existing == managedDownloadConfigNoIPv6,
              existing != targetConfig
        else {
            return
        }
        try? Data(targetConfig.utf8).write(to: configURL, options: .atomic)
    }
}

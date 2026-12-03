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

    /// Writes `steam_dev.cfg` to optimize CDN download throughput under Wine when absent.
    ///
    /// Disables HTTP/2 download transport (known to bottleneck under Wine/WinHTTP) and
    /// allows Steam to ramp immediately up to 15 parallel CDN connections without
    /// overwriting any user-customized `steam_dev.cfg`.
    static func ensureDownloadConfig(steamRoot: URL) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: steamRoot.path(percentEncoded: false)) else {
            return
        }
        let configURL = steamRoot.appending(path: "steam_dev.cfg")
        guard !fileManager.fileExists(atPath: configURL.path(percentEncoded: false)) else {
            return
        }
        try? Data(managedDownloadConfig.utf8).write(to: configURL, options: .atomic)
    }
}

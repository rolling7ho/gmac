//
//  SteamLibrary+Downloads.swift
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

/// Active or paused Steam download telemetry read from a bottle's `appmanifest_*.acf`.
public struct SteamDownloadInfo: Equatable, Sendable {
    public let appId: Int
    public let name: String
    public let stateFlags: Int
    public let bytesDownloaded: Int64
    public let bytesToDownload: Int64
    public let isPaused: Bool
}

public extension SteamLibrary {
    /// Reads active or paused Steam downloads across all Steam library folders in a bottle.
    static func enumerateDownloads(bottleURL: URL) -> [SteamDownloadInfo] {
        guard let steamRoot = detectInstall(bottleURL: bottleURL) else { return [] }
        let roots = libraryRoots(steamRoot: steamRoot, bottleURL: bottleURL)
        var byAppId: [Int: SteamDownloadInfo] = [:]

        for library in roots {
            let steamApps = library.appending(path: "steamapps")
            guard let contents = try? FileManager.default.contentsOfDirectory(
                atPath: steamApps.path(percentEncoded: false)
            )
            else { continue }

            for filename in contents where filename.hasPrefix("appmanifest_") && filename.hasSuffix(".acf") {
                guard let manifest = SteamAppManifest(contentsOf: steamApps.appending(path: filename)),
                      !nonGameAppIds.contains(manifest.appId),
                      let totalBytes = manifest.bytesToDownload,
                      totalBytes > 0
                else { continue }

                let downloadingOrIncomplete = !manifest.isFullyInstalled
                    || (manifest.stateFlags & (256 | 512 | 1_024)) != 0
                guard downloadingOrIncomplete, byAppId[manifest.appId] == nil else { continue }

                let downloaded = max(0, manifest.bytesDownloaded ?? 0)
                let pausedFlag = (manifest.stateFlags & 512) != 0
                let activeTransferFlag = (manifest.stateFlags & 256) != 0
                let isPaused = pausedFlag || !activeTransferFlag

                byAppId[manifest.appId] = SteamDownloadInfo(
                    appId: manifest.appId,
                    name: manifest.name,
                    stateFlags: manifest.stateFlags,
                    bytesDownloaded: downloaded,
                    bytesToDownload: totalBytes,
                    isPaused: isPaused
                )
            }
        }

        return byAppId.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

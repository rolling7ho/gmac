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

import Darwin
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

private final class DownloadScanCache: @unchecked Sendable {
    struct FileStamp: Equatable {
        let size: off_t
        let mtimeSec: Int
        let mtimeNsec: Int
    }

    private struct DirEntry {
        let mtimeSec: Int
        let mtimeNsec: Int
        let acfFiles: [String]
    }

    private struct ManifestEntry {
        let stamp: FileStamp
        let info: SteamDownloadInfo?
    }

    static let shared = DownloadScanCache()

    private let lock = NSLock()
    private var dirEntries: [String: DirEntry] = [:]
    private var manifestEntries: [String: ManifestEntry] = [:]

    func acfFiles(in steamAppsURL: URL) -> [String] {
        let dirPath = steamAppsURL.path(percentEncoded: false)
        var dirStat = stat()
        guard stat(dirPath, &dirStat) == 0 else {
            return []
        }
        let mtimeSec = dirStat.st_mtimespec.tv_sec
        let mtimeNsec = dirStat.st_mtimespec.tv_nsec

        lock.lock()
        if let cached = dirEntries[dirPath],
           cached.mtimeSec == mtimeSec,
           cached.mtimeNsec == mtimeNsec {
            lock.unlock()
            return cached.acfFiles
        }
        lock.unlock()

        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dirPath) else {
            return []
        }
        let acfFiles = contents.filter { $0.hasPrefix("appmanifest_") && $0.hasSuffix(".acf") }

        lock.lock()
        if dirEntries.count > 256 {
            dirEntries.removeAll(keepingCapacity: true)
        }
        dirEntries[dirPath] = DirEntry(mtimeSec: mtimeSec, mtimeNsec: mtimeNsec, acfFiles: acfFiles)
        lock.unlock()
        return acfFiles
    }

    func downloadInfo(for acfURL: URL, nonGameAppIds: Set<Int>) -> SteamDownloadInfo? {
        let path = acfURL.path(percentEncoded: false)
        var fileStat = stat()
        guard stat(path, &fileStat) == 0 else {
            return nil
        }
        let stamp = FileStamp(
            size: fileStat.st_size,
            mtimeSec: fileStat.st_mtimespec.tv_sec,
            mtimeNsec: fileStat.st_mtimespec.tv_nsec
        )

        lock.lock()
        if let cached = manifestEntries[path], cached.stamp == stamp {
            lock.unlock()
            return cached.info
        }
        lock.unlock()

        let info = Self.parseDownloadInfo(from: acfURL, nonGameAppIds: nonGameAppIds)

        lock.lock()
        if manifestEntries.count > 4_096 {
            manifestEntries.removeAll(keepingCapacity: true)
        }
        manifestEntries[path] = ManifestEntry(stamp: stamp, info: info)
        lock.unlock()
        return info
    }

    private static func parseDownloadInfo(from acfURL: URL, nonGameAppIds: Set<Int>) -> SteamDownloadInfo? {
        guard let manifest = SteamAppManifest(contentsOf: acfURL),
              !nonGameAppIds.contains(manifest.appId),
              let totalBytes = manifest.bytesToDownload,
              totalBytes > 0
        else {
            return nil
        }

        let downloadingOrIncomplete = !manifest.isFullyInstalled
            || (manifest.stateFlags & (256 | 512 | 1_024)) != 0
        guard downloadingOrIncomplete else {
            return nil
        }

        let downloaded = max(0, manifest.bytesDownloaded ?? 0)
        let pausedFlag = (manifest.stateFlags & 512) != 0
        let activeTransferFlag = (manifest.stateFlags & 256) != 0
        let isPaused = pausedFlag || !activeTransferFlag

        return SteamDownloadInfo(
            appId: manifest.appId,
            name: manifest.name,
            stateFlags: manifest.stateFlags,
            bytesDownloaded: downloaded,
            bytesToDownload: totalBytes,
            isPaused: isPaused
        )
    }
}

public extension SteamLibrary {
    /// Reads active or paused Steam downloads across all Steam library folders in a bottle.
    static func enumerateDownloads(bottleURL: URL) -> [SteamDownloadInfo] {
        guard let steamRoot = detectInstall(bottleURL: bottleURL) else { return [] }
        let roots = libraryRoots(steamRoot: steamRoot, bottleURL: bottleURL)
        var byAppId: [Int: SteamDownloadInfo] = [:]

        for library in roots {
            let steamApps = library.appending(path: "steamapps")
            let acfFiles = DownloadScanCache.shared.acfFiles(in: steamApps)

            for filename in acfFiles {
                guard let info = DownloadScanCache.shared.downloadInfo(
                    for: steamApps.appending(path: filename),
                    nonGameAppIds: nonGameAppIds
                ),
                    byAppId[info.appId] == nil
                else { continue }

                byAppId[info.appId] = info
            }
        }

        return byAppId.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

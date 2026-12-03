//
//  SteamArtworkIndex.swift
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

/// One reading of Steam's cached library art, keyed by App ID.
///
/// Steam stores each app's art under `appcache/librarycache/<appid>/`, either
/// directly or in one or more hashed subfolders. Looking a game up used to walk
/// that app's folder again for every URL a caller wanted, and the home and
/// library screens ask for several per game, so a large library performed
/// hundreds of directory walks per refresh. This type walks the whole cache
/// once and answers every lookup from memory.
///
/// The index is a value built for one scan. Build it again on the next scan so
/// art Steam has just downloaded is seen.
public struct SteamArtworkIndex: Sendable {
    /// The file names available for each App ID, first occurrence winning.
    private let namesByApp: [Int: [String: URL]]
    /// The first direct `.jpg` in each App ID's own folder, which is the icon.
    private let directJPGByApp: [Int: URL]

    private struct IndexCacheEntry {
        let mtimeSec: Int
        let mtimeNsec: Int
        let cachedAt: Date
        let appIDs: Set<Int>?
        let index: SteamArtworkIndex
    }

    private static let indexCache = IndexCache()

    /// Returns a cached index for `steamRoot` when `appcache/librarycache` has
    /// not changed within the cache window, avoiding repeated tree walks
    /// across `home.summary` refreshes.
    public static func cached(steamRoot: URL, appIDs: Set<Int>? = nil) -> SteamArtworkIndex {
        let cacheDir = steamRoot.appending(path: "appcache").appending(path: "librarycache")
        let key = cacheDir.standardizedFileURL.path(percentEncoded: false)
        var dirStat = stat()
        let hasStat = stat(key, &dirStat) == 0
        let mtimeSec = hasStat ? dirStat.st_mtimespec.tv_sec : 0
        let mtimeNsec = hasStat ? dirStat.st_mtimespec.tv_nsec : 0
        if let existing = indexCache.get(
            key: key,
            mtimeSec: mtimeSec,
            mtimeNsec: mtimeNsec,
            maxAge: 300,
            appIDs: appIDs
        ) {
            return existing
        }
        let built = SteamArtworkIndex(steamRoot: steamRoot, appIDs: appIDs)
        indexCache.store(built, key: key, mtimeSec: mtimeSec, mtimeNsec: mtimeNsec, appIDs: appIDs)
        return built
    }

    private final class IndexCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: IndexCacheEntry] = [:]

        func get(
            key: String,
            mtimeSec: Int,
            mtimeNsec: Int,
            maxAge: TimeInterval,
            appIDs: Set<Int>?
        ) -> SteamArtworkIndex? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = entries[key],
                  entry.mtimeSec == mtimeSec,
                  entry.mtimeNsec == mtimeNsec,
                  Date().timeIntervalSince(entry.cachedAt) < maxAge
            else {
                return nil
            }
            if let cachedAppIDs = entry.appIDs {
                guard let requestedAppIDs = appIDs, requestedAppIDs.isSubset(of: cachedAppIDs) else {
                    return nil
                }
            }
            return entry.index
        }

        func store(
            _ index: SteamArtworkIndex,
            key: String,
            mtimeSec: Int,
            mtimeNsec: Int,
            appIDs: Set<Int>?
        ) {
            lock.lock()
            defer { lock.unlock() }
            if entries.count > 16 {
                entries.removeAll(keepingCapacity: true)
            }
            entries[key] = IndexCacheEntry(
                mtimeSec: mtimeSec,
                mtimeNsec: mtimeNsec,
                cachedAt: Date(),
                appIDs: appIDs,
                index: index
            )
        }
    }

    /// Builds an index of every file under the Steam library cache.
    ///
    /// - Parameter steamRoot: The directory that contains `appcache`.
    public init(steamRoot: URL) {
        self.init(steamRoot: steamRoot, appIDs: nil)
    }

    /// Builds an index scoped to `appIDs` when non-nil, avoiding full-cache directory walks.
    public init(steamRoot: URL, appIDs: Set<Int>?) {
        let cache = steamRoot.appending(path: "appcache").appending(path: "librarycache")
        if let appIDs {
            (self.namesByApp, self.directJPGByApp) = Self.scanScopedCache(cache: cache, appIDs: appIDs)
        } else {
            (self.namesByApp, self.directJPGByApp) = Self.scanFullCache(cache: cache)
        }
    }

    private static func scanScopedCache(
        cache: URL,
        appIDs: Set<Int>
    ) -> (namesByApp: [Int: [String: URL]], directJPGByApp: [Int: URL]) {
        var namesByApp: [Int: [String: URL]] = [:]
        var directJPGByApp: [Int: URL] = [:]
        guard !appIDs.isEmpty else {
            return (namesByApp, directJPGByApp)
        }

        for appID in appIDs {
            let appDir = cache.appending(path: String(appID))
            guard let enumerator = FileManager.default.enumerator(
                at: appDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            else { continue }

            let marker = "/\(appID)/"
            while let url = enumerator.nextObject() as? URL {
                guard !url.hasDirectoryPath else { continue }
                let name = url.lastPathComponent
                namesByApp[appID, default: [:]][name] = url

                let path = url.path(percentEncoded: false)
                if let range = path.range(of: marker, options: .backwards) {
                    let rest = path[range.upperBound...]
                    if !rest.contains("/"),
                       url.pathExtension.lowercased() == "jpg",
                       directJPGByApp[appID] == nil {
                        directJPGByApp[appID] = url
                    }
                }
            }
        }

        if let topEntries = try? FileManager.default.contentsOfDirectory(
            at: cache,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in topEntries where !url.hasDirectoryPath {
                let name = url.lastPathComponent
                if let flatID = flatFileAppID(name), appIDs.contains(flatID) {
                    namesByApp[flatID, default: [:]][name] = url
                }
            }
        }

        return (namesByApp, directJPGByApp)
    }

    private static func scanFullCache(
        cache: URL
    ) -> (namesByApp: [Int: [String: URL]], directJPGByApp: [Int: URL]) {
        var namesByApp: [Int: [String: URL]] = [:]
        var directJPGByApp: [Int: URL] = [:]

        guard let enumerator = FileManager.default.enumerator(
            at: cache,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        else {
            return (namesByApp, directJPGByApp)
        }

        while let url = enumerator.nextObject() as? URL {
            // The enumerator marks directories without a separate `stat`, and
            // a stat per cached file was the cost this index exists to remove.
            guard !url.hasDirectoryPath else { continue }
            let name = url.lastPathComponent

            // Everything after `librarycache` is the part that names the app.
            // Reading the path once avoids both per-file standardisation and
            // the assumption that the file system spells the prefix the same
            // way the caller did.
            let path = url.path(percentEncoded: false)
            guard let marker = path.range(of: "/librarycache/", options: .backwards) else { continue }
            let relative = path[marker.upperBound...]

            if let slash = relative.firstIndex(of: "/") {
                let first = relative[..<slash]
                guard let appID = Int(first) else { continue }
                namesByApp[appID, default: [:]][name] = url

                // A file directly in the app folder is the icon; one below a
                // hash folder is artwork.
                let rest = relative[relative.index(after: slash)...]
                if !rest.contains("/"),
                   url.pathExtension.lowercased() == "jpg",
                   directJPGByApp[appID] == nil {
                    directJPGByApp[appID] = url
                }
            } else if let flatID = Self.flatFileAppID(String(relative)) {
                // The flat layout Steam used before one folder per app.
                namesByApp[flatID, default: [:]][name] = url
            }
        }

        return (namesByApp, directJPGByApp)
    }

    /// The art that crops best to a card: landscape first, portrait as fallback.
    public func artworkURL(appID: Int) -> URL? {
        first(
            named: ["library_header.jpg", "header.jpg", "\(appID)_header.jpg"]
                + ["library_capsule.jpg", "library_600x900.jpg", "\(appID)_library_600x900.jpg"],
            for: appID
        )
    }

    /// The art that crops best to a square icon: portrait first.
    public func iconArtworkURL(appID: Int) -> URL? {
        first(
            named: ["library_600x900.jpg", "library_capsule.jpg", "\(appID)_library_600x900.jpg"]
                + ["library_header.jpg", "header.jpg", "\(appID)_header.jpg"],
            for: appID
        )
    }

    /// The small square icon Steam keeps directly in the app's folder.
    public func iconURL(appID: Int) -> URL? {
        directJPGByApp[appID]
    }

    /// The game's logo, if Steam cached one.
    public func logoURL(appID: Int) -> URL? {
        first(named: ["logo.png", "\(appID)_logo.png"], for: appID)
    }

    private func first(named names: [String], for appID: Int) -> URL? {
        guard let files = namesByApp[appID] else { return nil }
        for name in names {
            if let url = files[name] {
                return url
            }
        }
        return nil
    }

    /// The App ID from a flat cache file such as `12345_header.jpg`.
    private static func flatFileAppID(_ filename: String) -> Int? {
        guard let separator = filename.firstIndex(of: "_") else { return nil }
        return Int(filename[filename.startIndex ..< separator])
    }
}

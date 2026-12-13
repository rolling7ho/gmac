//
//  WineDLLOverrideImportCheck.swift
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

extension Wine {
    /// Per-scope overrides recently imported for each bottle, used while
    /// wineserver may not yet have flushed `user.reg` to disk.
    @MainActor static var recentImportedScopes: [URL: [String: (overrides: [String: String], at: Date)]] = [:]

    /// Clears the short-lived memoized override scope cache for `bottleURL`.
    @MainActor
    public static func invalidateRecentImportedScopes(for bottleURL: URL) {
        recentImportedScopes.removeValue(forKey: bottleURL)
        recentImportedScopes.removeValue(forKey: bottleURL.standardizedFileURL)
    }

    @MainActor
    static func recordImportedScopes(
        _ parsed: [(key: String, overrides: [String: String])],
        bottle: Bottle
    ) {
        let now = Date()
        let key = bottle.url.standardizedFileURL
        var bottleScopes = recentImportedScopes[key] ?? [:]
        for scope in parsed {
            let expected = normalizedOverrides(scope.overrides)
            bottleScopes[scope.key.lowercased()] = (expected, now)
        }
        recentImportedScopes[key] = bottleScopes
    }

    /// Whether the registry already holds `document`, so a launch can skip the
    /// import, which is a whole wine process ahead of the program it starts.
    ///
    /// wineserver writes `user.reg` some time after a change, up to half a
    /// minute, so for a while after an import the file still shows what was
    /// there before. Overlaying recent per-scope writes from this process onto
    /// the disk snapshot avoids redundant `reg import` spawns even when two
    /// different programs launch within the same minute.
    @MainActor
    static func isAlreadyImported(
        _ document: String, scopes: [(key: String, overrides: [String: String])], bottle: Bottle
    ) -> Bool {
        let now = Date()
        let key = bottle.url.standardizedFileURL
        let recent = (recentImportedScopes[key] ?? [:]).filter {
            now.timeIntervalSince($0.value.at) < 60
        }
        recentImportedScopes[key] = recent.isEmpty ? nil : recent

        var current: [String: [String: String]]?
        return scopes.allSatisfy { scope in
            let scopeKey = scope.key.lowercased()
            let expected = normalizedOverrides(scope.overrides)
            if let recentEntry = recent[scopeKey] {
                return recentEntry.overrides == expected
            }
            let diskSections = current ?? dllOverrideSections(bottleURL: bottle.url)
            current = diskSections
            return (diskSections[scopeKey] ?? [:]) == expected
        }
    }

    private static func normalizedOverrides(_ overrides: [String: String]) -> [String: String] {
        Dictionary(
            overrides
                .filter { isRenderable(dll: $0.key, mode: $0.value) }
                .map { ($0.key.lowercased(), $0.value.lowercased()) },
            uniquingKeysWith: { _, last in last }
        )
    }

    /// Every `DllOverrides` key in the prefix's `user.reg`, and every per-program
    /// `Direct3D` key the sync also writes, keyed by its lower-cased `HKCU\…`
    /// path, with each value lower-cased.
    static func dllOverrideSections(bottleURL: URL) -> [String: [String: String]] {
        guard let snap = WineRegistryFile.snapshot(bottleURL: bottleURL, hiveFileName: "user.reg") else {
            return [:]
        }
        var sections: [String: [String: String]] = [:]
        for path in snap.sectionKeys {
            let synced = path.hasSuffix("\\dlloverrides")
                || (path.hasPrefix("software\\wine\\appdefaults\\") && path.hasSuffix("\\direct3d"))
            guard synced, let entries = snap.entries(subkeyLowercased: path) else { continue }
            var lowerEntries: [String: String] = [:]
            lowerEntries.reserveCapacity(entries.count)
            for (name, value) in entries {
                lowerEntries[name] = value.lowercased()
            }
            sections[#"hkcu\"# + path] = lowerEntries
        }
        return sections
    }
}

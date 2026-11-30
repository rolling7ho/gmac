//
//  GameDBLoader.swift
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

/// Loads game database entries from a bundled JSON resource.
///
/// Follows the ``PatternLoader`` pattern: a caseless enum with static
/// methods for loading from a URL or from the default bundled resource.
public enum GameDBLoader {
    /// The top-level container for ``GameDB.json``.
    private struct GameDBFile: Codable {
        let version: Int
        let entries: [GameDBEntry]
    }

    /// Loads game database entries from the given URL.
    ///
    /// - Parameter url: A file URL pointing to a ``GameDB.json`` file.
    /// - Returns: The decoded array of game entries.
    /// - Throws: If the file cannot be read or decoded.
    public static func loadEntries(from url: URL) throws -> [GameDBEntry] {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(GameDBFile.self, from: data)
        return file.entries
    }

    /// The decoded bundled database, read once.
    ///
    /// The resource is immutable for the life of the process and callers
    /// receive value copies, so decoding on every access wasted work: matching,
    /// the GameDB tab and the bridge each asked for it independently.
    private static let bundledEntries: [GameDBEntry] = loadBundledEntries()

    /// Loads the default bundled game database.
    ///
    /// Returns an empty array if the resource is missing or cannot be
    /// decoded. In debug builds, a missing resource triggers a fatal error.
    public static func loadDefaults() -> [GameDBEntry] {
        bundledEntries
    }

    private static func loadBundledEntries() -> [GameDBEntry] {
        guard let url = Bundle.module.url(forResource: "GameDB", withExtension: "json") else {
            #if DEBUG
            fatalError("Missing resource: GameDB.json in Bundle.module")
            #else
            return []
            #endif
        }
        do {
            return try loadEntries(from: url)
        } catch {
            #if DEBUG
            fatalError("Failed to load GameDB: \(error)")
            #else
            return []
            #endif
        }
    }
}

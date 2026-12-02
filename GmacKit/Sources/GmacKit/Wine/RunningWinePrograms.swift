//
//  RunningWinePrograms.swift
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

/// What Wine is running right now, read from the Mac's process list.
///
/// From `ps` rather than ``ProcessRegistry``: the registry only knows what this
/// launch of Gmac started, and Steam, a game it started, or a game opened
/// from a Dock shortcut while Gmac was closed are all missing from it.
public enum RunningWinePrograms {
    /// Whether any Wine server is up, which is true while anything at all runs
    /// in a PC, background services included.
    public static var anyRunning: Bool {
        HostProcessInspector.hasRunningWineserver()
    }

    /// The names of the programs a person would recognise as running, such as
    /// "Steam" and "Teardown", without Wine's services and Steam's helpers.
    public static func names() -> [String] {
        names(fromArguments: HostProcessInspector.snapshot().map(\.commandLine))
    }

    /// Compiled once. Each evaluation of a regex literal builds a matcher, and
    /// this one runs against every line of a process list that can be thousands
    /// of entries long.
    /// `Regex` is not marked `Sendable`, but this value is immutable and
    /// `firstMatch` does not mutate it, so sharing the compiled matcher is safe.
    private nonisolated(unsafe) static let wineImagePattern =
        /[A-Za-z]:\\[^"]*?\\([^\\"]+?)\.exe/.ignoresCase()

    static func names(fromArguments arguments: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for line in arguments {
            guard let match = line.firstMatch(of: wineImagePattern) else { continue }
            let image = String(match.1)
            guard ProcessKind.classify("\(image).exe") == .app,
                  !helperNames.contains(image.lowercased())
            else { continue }
            let name = displayName(for: image)
            if seen.insert(name.lowercased()).inserted {
                result.append(name)
            }
        }
        return result
    }

    /// Processes that run beside a program rather than being one.
    private static let helperNames: Set<String> = [
        "steamwebhelper", "steamservice", "crashhandler", "crashhandler64",
        "steamerrorreporter", "steamerrorreporter64",
        "gameoverlayui", "gameoverlayui64", "unitycrashhandler64", "winedbg", "wineconsole",
        "gmacdiscordbridge"
    ]

    /// "steam" reads as "Steam"; a name already in mixed case is the game's own.
    static func displayName(for image: String) -> String {
        guard image == image.lowercased() || image == image.uppercased() else { return image }
        return image.prefix(1).uppercased() + image.dropFirst().lowercased()
    }
}

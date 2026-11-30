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
        processList().contains { $0.contains("/bin/wineserver") }
    }

    /// The names of the programs a person would recognise as running, such as
    /// "Steam" and "Teardown", without Wine's services and Steam's helpers.
    public static func names() -> [String] {
        names(fromArguments: processList())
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

    /// A process list shared by callers that run within the same refresh.
    ///
    /// The sidebar asks `anyRunning` and `names()` in the same tick, and each
    /// call used to spawn its own `ps`. A snapshot this short-lived cannot hide
    /// a state change a person would notice, and it collapses the duplicate
    /// spawns that a poll makes.
    private static let snapshot = ProcessSnapshot()
    private static let snapshotLifetime: TimeInterval = 0.5

    /// Each process's command line.
    private static func processList() -> [String] {
        if let cached = snapshot.lines(youngerThan: snapshotLifetime) {
            return cached
        }
        let lines = readProcessList()
        snapshot.store(lines)
        return lines
    }

    private static func readProcessList() -> [String] {
        let list = Process()
        list.executableURL = URL(filePath: "/bin/ps")
        list.arguments = ["-axww", "-o", "args="]
        let pipe = Pipe()
        list.standardOutput = pipe
        list.standardError = FileHandle.nullDevice
        do {
            try list.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        list.waitUntilExit()
        // Lossy decoding ensures non-UTF-8 arguments in unrelated host processes do not hide Wine processes.
        // swiftlint:disable:next optional_data_string_conversion
        let output = String(decoding: data, as: UTF8.self)
        return output.split(separator: "\n").map(String.init)
    }

    /// Lock-protected, short-lived cache of one `ps` reading.
    private final class ProcessSnapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var storedLines: [String] = []
        private var storedAt = Date.distantPast

        func lines(youngerThan lifetime: TimeInterval) -> [String]? {
            lock.lock()
            defer { lock.unlock() }
            guard Date().timeIntervalSince(storedAt) < lifetime else { return nil }
            return storedLines
        }

        func store(_ lines: [String]) {
            lock.lock()
            defer { lock.unlock() }
            storedLines = lines
            storedAt = Date()
        }
    }
}

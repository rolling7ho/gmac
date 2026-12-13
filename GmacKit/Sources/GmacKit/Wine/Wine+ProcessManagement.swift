//
//  Wine+ProcessManagement.swift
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
import os.log

private let processLogger = Logger(
    subsystem: Bundle.gmacBundleIdentifier,
    category: "Wine.ProcessManagement"
)

// MARK: - Wine Process Management Helpers

public extension Wine {
    /// Probes whether a wineserver is currently running for the given bottle.
    ///
    /// Uses `wineserver -k0` which sends signal 0 (a no-op) to the wineserver.
    /// Exit code 0 means the wineserver is alive; any other code (or error)
    /// means it is not running. This does **not** spawn a new wineserver.
    ///
    /// - Parameter bottle: The bottle whose wineserver to probe.
    /// - Returns: `true` if the wineserver is active, `false` otherwise.
    @MainActor
    static func isWineserverRunning(for bottle: Bottle) async -> Bool {
        // Fast path: check running wineserver processes and their WINEPREFIX
        // directly from KERN_PROCARGS2 before spawning `wineserver -k0`.
        if let running = HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) {
            return running
        }

        // Deliberately does NOT go through runWineserverProcess: a -k0 probe
        // only needs WINEPREFIX, while the full path builds the entire launch
        // environment and creates + retention-scans a log file per call.
        let running: Bool = await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = GmacWineInstaller.binFolder.appending(path: "wineserver")
            process.arguments = ["-k0"]
            process.environment = ["WINEPREFIX": bottle.url.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { probe in
                continuation.resume(returning: probe.terminationStatus == 0)
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }

        processLogger.debug(
            "Wineserver probe for '\(bottle.settings.name)': \(running ? "active" : "idle")"
        )
        return running
    }

    /// Lists the bottle's Wine processes as `tasklist.exe` reports them.
    ///
    /// `tasklist.exe` is a Wine process in the bottle, so unlike the `-k0` probe
    /// above it runs with the bottle's full environment, the way any other helper
    /// does. What it skips is the log file. The Processes page polls this every
    /// few seconds, as does the Steam client driver while it watches Steam, and a
    /// log per call buried the launch logs people are asked to attach.
    ///
    /// - Parameter bottle: The bottle whose processes to list.
    /// - Returns: The parsed process list.
    /// - Throws: An error if `tasklist.exe` cannot be started.
    @MainActor
    static func listProcesses(for bottle: Bottle) async throws -> [WineProcess] {
        if HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) == false {
            return []
        }
        let output = try await runWineWithBottle(
            ["tasklist.exe", "/FO", "CSV"], bottle: bottle, createsLogFile: false
        )
        return parseTasklistOutput(output)
    }

    /// Parses the CSV output of `tasklist.exe` into an array of ``WineProcess`` values.
    ///
    /// The expected format is quoted CSV with a header line:
    /// ```
    /// "Image Name","PID","Session Name","Session#","Mem Usage"
    /// "game.exe","42","Console","0","24 K"
    /// ```
    ///
    /// Lines that cannot be parsed (wrong field count, non-numeric PID) are silently skipped.
    /// All returned processes have ``ProcessSource/untracked`` source; the caller should
    /// update the source after merging with ``ProcessRegistry`` data.
    ///
    /// - Parameter output: The raw string output from `tasklist.exe`.
    /// - Returns: An array of parsed ``WineProcess`` instances.
    static func parseTasklistOutput(_ output: String) -> [WineProcess] {
        let lines = output.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
        var processes: [WineProcess] = []
        processes.reserveCapacity(lines.count)

        for line in lines {
            let fields = parseCSVFields(line)

            // Require at least 5 fields: Image Name, PID, Session Name, Session#, Mem Usage
            guard fields.count >= 5 else { continue }

            // Skip the header line
            if fields[1] == "PID" { continue }

            // Parse the PID
            guard let pid = Int32(fields[1]) else { continue }

            let imageName = fields[0]
            let memoryUsage = fields[4]

            processes.append(WineProcess(
                imageName: imageName,
                winePID: pid,
                memoryUsage: memoryUsage,
                kind: ProcessKind.classify(imageName)
            ))
        }

        return processes
    }

    /// Splits a single CSV line into unquoted fields so commas inside quoted
    /// values such as `"24,576 K"` remain part of the field.
    private static func parseCSVFields(_ line: Substring) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var index = line.startIndex

        while index < line.endIndex {
            let character = line[index]
            if character == "\"" {
                let nextIndex = line.index(after: index)
                if inQuotes, nextIndex < line.endIndex, line[nextIndex] == "\"" {
                    current.append("\"")
                    index = line.index(after: nextIndex)
                    continue
                }
                inQuotes.toggle()
            } else if character == ",", !inQuotes {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
            index = line.index(after: index)
        }

        fields.append(current.trimmingCharacters(in: .whitespaces))
        return fields
    }

    /// Sends a graceful kill request for a single Wine process via `taskkill.exe`.
    ///
    /// This asks the process to terminate cleanly. If the process has already
    /// exited, the error is silently ignored.
    ///
    /// - Parameters:
    ///   - winePID: The Wine/Windows PID to terminate.
    ///   - bottle: The bottle containing the process.
    @MainActor
    static func gracefulKillProcess(winePID: Int32, bottle: Bottle) async {
        do {
            try await Wine.runWine(
                ["taskkill.exe", "/PID", String(winePID)],
                bottle: bottle
            )
            processLogger.info("Sent graceful kill to Wine PID \(winePID)")
        } catch {
            processLogger.debug(
                "Graceful kill for Wine PID \(winePID) failed (process may have exited): \(error.localizedDescription)"
            )
        }
    }

    /// Sends a forced kill request for a single Wine process via `taskkill.exe /F`.
    ///
    /// This forcefully terminates the process without giving it a chance to
    /// clean up. If the process has already exited, the error is silently ignored.
    ///
    /// - Parameters:
    ///   - winePID: The Wine/Windows PID to terminate.
    ///   - bottle: The bottle containing the process.
    @MainActor
    static func forceKillProcess(winePID: Int32, bottle: Bottle) async {
        do {
            try await Wine.runWine(
                ["taskkill.exe", "/PID", String(winePID), "/F"],
                bottle: bottle
            )
            processLogger.info("Sent force kill to Wine PID \(winePID)")
        } catch {
            processLogger.debug(
                "Force kill for Wine PID \(winePID) failed (process may have exited): \(error.localizedDescription)"
            )
        }
    }

    /// Force-terminates processes matching each Windows executable image name via
    /// `taskkill.exe /IM <name> /F`.
    @MainActor
    static func forceKillProcesses(named imageNames: [String], bottle: Bottle) async {
        for imageName in imageNames where !imageName.isEmpty {
            do {
                _ = try await runWineWithBottle(
                    ["taskkill.exe", "/IM", imageName, "/F"],
                    bottle: bottle,
                    createsLogFile: false
                )
                processLogger.info("Sent force kill to Windows image '\(imageName)'")
            } catch {
                processLogger.debug(
                    "Force kill for '\(imageName)' finished with error: \(error.localizedDescription)"
                )
            }
        }
    }
}

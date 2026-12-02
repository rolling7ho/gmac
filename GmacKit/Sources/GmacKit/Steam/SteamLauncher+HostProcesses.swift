//
//  SteamLauncher+HostProcesses.swift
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
    /// Whether `steam.exe` is running in the bottle.
    ///
    /// Resolves directly from `KERN_PROCARGS2` (`steam.exe` + `WINEPREFIX`)
    /// when available, falling back to `tasklist.exe` only when a host
    /// `steam.exe` has an unreadable `WINEPREFIX`.
    @MainActor
    static func isClientRunning(bottle: Bottle, hostSteamPIDs: Set<Int32>) async -> Bool {
        guard !hostSteamPIDs.isEmpty else {
            return false
        }
        if let running = HostProcessInspector.isProcessRunning(
            imageName: "steam.exe",
            inBottleAt: bottle.url
        ) {
            return running
        }
        return await WineSteamClientDriver(bottle: bottle).processList()
            .contains { $0.imageName.lowercased() == "steam.exe" }
    }

    /// The host process IDs of every process whose Windows image is `steam.exe`,
    /// in any bottle. Reads kernel process metadata directly without spawning `ps`.
    static func hostSteamPIDs() async -> Set<Int32> {
        imagePIDs(named: "steam.exe", in: HostProcessInspector.snapshot())
    }

    /// The host process IDs of every process whose Windows image is
    /// `steamwebhelper.exe`, in any bottle.
    static func hostSteamWebHelperPIDs() async -> Set<Int32> {
        imagePIDs(named: "steamwebhelper.exe", in: HostProcessInspector.snapshot())
    }

    /// The host process IDs of every `steam.exe` and `steamwebhelper.exe`,
    /// read from one process snapshot.
    static func hostSteamProcessIDs() async -> (steam: Set<Int32>, webHelper: Set<Int32>) {
        let entries = HostProcessInspector.snapshot()
        return (
            steam: imagePIDs(named: "steam.exe", in: entries),
            webHelper: imagePIDs(named: "steamwebhelper.exe", in: entries)
        )
    }

    private static func imagePIDs(
        named imageName: String,
        in entries: [HostProcessInspector.Entry]
    ) -> Set<Int32> {
        let target = imageName.lowercased()
        return Set(entries.compactMap { entry -> Int32? in
            let image = entry.argv0.split(separator: "\\").last ?? Substring(entry.argv0)
            return image.lowercased() == target ? entry.pid : nil
        })
    }

    /// The IDs in a `ps -Ao pid=,comm=` listing whose command is a Windows
    /// `steam.exe`.
    internal static func steamPIDs(inProcessListing output: String) -> Set<Int32> {
        imagePIDs(named: "steam.exe", inProcessListing: output)
    }

    /// The IDs in a `ps -Ao pid=,comm=` listing whose command is a Windows
    /// `steamwebhelper.exe`.
    internal static func steamWebHelperPIDs(inProcessListing output: String) -> Set<Int32> {
        imagePIDs(named: "steamwebhelper.exe", inProcessListing: output)
    }

    private static func imagePIDs(named imageName: String, inProcessListing output: String) -> Set<Int32> {
        let target = imageName.lowercased()
        return Set(output.split(whereSeparator: \.isNewline).compactMap { line -> Int32? in
            let fields = line.trimmingCharacters(in: .whitespaces)
                .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard fields.count == 2, let pid = Int32(fields[0]) else {
                return nil
            }
            let image = fields[1].split(separator: "\\").last ?? fields[1]
            return image.lowercased() == target ? pid : nil
        })
    }
}

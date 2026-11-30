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
    /// Without a `steam.exe` anywhere on the host the answer is no, and no Wine
    /// process is started to find that out.
    @MainActor
    static func isClientRunning(bottle: Bottle, hostSteamPIDs: Set<Int32>) async -> Bool {
        guard !hostSteamPIDs.isEmpty else {
            return false
        }
        return await WineSteamClientDriver(bottle: bottle).processList()
            .contains { $0.imageName.lowercased() == "steam.exe" }
    }

    /// The host process IDs of every process whose Windows image is `steam.exe`,
    /// in any bottle. Wine's processes carry their Windows path in the host
    /// process list, so this costs one `ps` and no Wine process.
    static func hostSteamPIDs() async -> Set<Int32> {
        let output = await hostProcessListing()
        return steamPIDs(inProcessListing: output)
    }

    /// The host process IDs of every process whose Windows image is
    /// `steamwebhelper.exe`, in any bottle.
    static func hostSteamWebHelperPIDs() async -> Set<Int32> {
        let output = await hostProcessListing()
        return steamWebHelperPIDs(inProcessListing: output)
    }

    /// The host process IDs of every `steam.exe` and `steamwebhelper.exe`,
    /// read from one process listing.
    ///
    /// Status polling asked for both on every tick, and each request spawned
    /// its own `ps`. They are two answers to the same reading.
    static func hostSteamProcessIDs() async -> (steam: Set<Int32>, webHelper: Set<Int32>) {
        let output = await hostProcessListing()
        return (
            steam: steamPIDs(inProcessListing: output),
            webHelper: steamWebHelperPIDs(inProcessListing: output)
        )
    }

    private static func hostProcessListing() async -> String {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/ps")
            process.arguments = ["-Ao", "pid=,comm="]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else {
                return ""
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(bytes: data, encoding: .utf8) ?? ""
        }.value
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

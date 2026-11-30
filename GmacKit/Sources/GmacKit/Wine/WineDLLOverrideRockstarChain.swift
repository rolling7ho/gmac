//
//  WineDLLOverrideRockstarChain.swift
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
    /// The launcher executables a launch should write entries for ahead of
    /// time, because something other than Gmac starts them.
    ///
    /// Rockstar's chain, when the game being launched is a Rockstar title,
    /// whether or not Rockstar's launcher is installed yet: the first run of
    /// one installs the launcher and starts it in the same session. Otherwise
    /// it rides along with Steam and Rockstar launches once the launcher is
    /// installed in the bottle, or once a Rockstar title is in its Steam
    /// library: a Steam client that stays up while the game installs the
    /// launcher is the same session, and a title started from Steam's own
    /// window never passes through Gmac's launch path to get an entry then.
    ///
    /// `AppDefaults` is keyed on the file name alone, so the entry is the same
    /// for any `Launcher.exe` in the bottle. Once Rockstar's launcher is there,
    /// another program by that name gets the Rockstar layout until its own
    /// launch from Gmac writes its own entry (and loses it again at the next
    /// Steam launch). A game's own `Launcher.exe` keeps the game's plan during
    /// that game's Steam launch, since game executables are written first.
    static func chainExecutables(
        for launcher: LauncherType?, descendantLaunchers: [LauncherType] = [], bottleURL: URL
    ) -> [String] {
        let rockstarSession = descendantLaunchers.contains(.rockstar)
            || ((launcher == .steam || launcher == .rockstar) && rockstarExpected(bottleURL: bottleURL))
        return rockstarSession ? LauncherType.rockstar.chainExecutables : []
    }

    /// Whether the bottle has Rockstar's launcher now, or a Rockstar title
    /// that will install it.
    static func rockstarExpected(bottleURL: URL) -> Bool {
        rockstarInstalled(bottleURL: bottleURL) || rockstarTitleInSteamLibrary(bottleURL: bottleURL)
    }

    /// Whether the bottle's Steam library holds a Rockstar title.
    static func rockstarTitleInSteamLibrary(bottleURL: URL) -> Bool {
        SteamLibrary.enumerate(bottleURL: bottleURL).contains {
            LauncherType.rockstarSteamAppIds.contains($0.appId)
        }
    }

    /// Whether the bottle has a `Rockstar Games` folder in either Program Files.
    static func rockstarInstalled(bottleURL: URL) -> Bool {
        let driveC = bottleURL.appending(path: "drive_c")
        return ["Program Files", "Program Files (x86)"].contains { programFiles in
            let folder = driveC.appending(path: programFiles).appending(path: "Rockstar Games")
            return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
        }
    }
}

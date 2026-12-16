//
//  WineNativeResolution+AppNap.swift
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
    private static let appNapWebHelperExecutables = [
        "steamwebhelper.exe",
        "EpicWebHelper.exe",
        "SocialClubHelper.exe",
        "Battle.net Helper.exe"
    ]

    /// Disables macOS App Nap when previously enabled on background Chromium
    /// launcher helpers so macOS does not suspend off-screen webviews during startup.
    static func launcherAppNapDefaults(bottle: Bottle) -> String {
        var document = ""
        for exe in appNapWebHelperExecutables {
            let key = "HKCU\\Software\\Wine\\AppDefaults\\\(exe)\\Mac Driver"
            let current = WineRegistryFile.readValue(bottleURL: bottle.url, key: key, valueName: "EnableAppNap")
            guard current?.uppercased() == "Y"
            else { continue }
            let header = "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\\(exe)\\Mac Driver]"
            document += "\(header)\n\"EnableAppNap\"=\"N\"\n\n"
        }
        return document
    }
}

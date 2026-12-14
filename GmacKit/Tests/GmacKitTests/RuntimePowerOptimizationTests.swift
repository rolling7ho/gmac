//
//  RuntimePowerOptimizationTests.swift
//  GmacKitTests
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
@testable import GmacKit
import Testing

@Suite("Runtime power optimizations")
struct RuntimePowerOptimizationTests {
    @Test("WineGameMode infoPlist keeps Game Mode keys and omits NSAppSleepDisabled")
    func wineGameModeInfoPlistOmitsAppSleepDisabled() {
        let plist = WineGameMode.infoPlist(fitBelowNotch: false)
        #expect(plist["LSApplicationCategoryType"] as? String == "public.app-category.games")
        #expect(plist["LSSupportsGameMode"] as? Bool == true)
        #expect(plist["GCSupportsGameMode"] as? Bool == true)
        #expect(plist["NSAppSleepDisabled"] == nil)
    }

    @Test("launcherAppNapDefaults sets EnableAppNap on webview helpers and respects overrides")
    @MainActor
    func launcherAppNapDefaultsBehavior() throws {
        let bottleURL = FileManager.default.temporaryDirectory
            .appending(path: "gmac-appnap-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bottleURL) }

        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        let initialDoc = Wine.launcherAppNapDefaults(bottle: bottle)
        for exe in [
            "steamwebhelper.exe",
            "EpicWebHelper.exe",
            "SocialClubHelper.exe",
            "Battle.net Helper.exe"
        ] {
            #expect(initialDoc.contains("[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\\(exe)\\Mac Driver]"))
        }
        #expect(initialDoc.contains("\"EnableAppNap\"=\"Y\""))
        #expect(!initialDoc.contains("steam.exe"))

        let userReg = """
        WINE REGISTRY Version 2
        ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

        [Software\\\\Wine\\\\AppDefaults\\\\steamwebhelper.exe\\\\Mac Driver] 1700000000
        "EnableAppNap"="N"
        """
        try Data(userReg.utf8).write(to: bottleURL.appending(path: "user.reg"))

        let overriddenDoc = Wine.launcherAppNapDefaults(bottle: bottle)
        #expect(!overriddenDoc.contains("steamwebhelper.exe"))
        #expect(overriddenDoc.contains("EpicWebHelper.exe"))
    }
}

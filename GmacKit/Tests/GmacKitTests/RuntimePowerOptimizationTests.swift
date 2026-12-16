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
    @Test("WineGameMode infoPlist keeps Game Mode keys and sets NSAppSleepDisabled")
    func wineGameModeInfoPlistDisablesAppSleep() {
        let plist = WineGameMode.infoPlist(fitBelowNotch: false)
        #expect(plist["LSApplicationCategoryType"] as? String == "public.app-category.games")
        #expect(plist["LSSupportsGameMode"] as? Bool == true)
        #expect(plist["GCSupportsGameMode"] as? Bool == true)
        #expect(plist["NSAppSleepDisabled"] as? Bool == true)
    }

    @Test("launcherAppNapDefaults repairs helpers with EnableAppNap=Y and leaves clean bottles empty")
    @MainActor
    func launcherAppNapDefaultsBehavior() throws {
        let bottleURL = FileManager.default.temporaryDirectory
            .appending(path: "gmac-appnap-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bottleURL) }

        let bottle = Bottle(bottleUrl: bottleURL, inFlight: false, isAvailable: true)

        let cleanDoc = Wine.launcherAppNapDefaults(bottle: bottle)
        #expect(cleanDoc.isEmpty)

        let disabledUserReg = """
        WINE REGISTRY Version 2
        ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

        [Software\\\\Wine\\\\AppDefaults\\\\steamwebhelper.exe\\\\Mac Driver] 1700000000
        "EnableAppNap"="N"
        """
        try Data(disabledUserReg.utf8).write(to: bottleURL.appending(path: "user.reg"))

        #expect(Wine.launcherAppNapDefaults(bottle: bottle).isEmpty)

        let staleUserReg = """
        WINE REGISTRY Version 2
        ;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000

        [Software\\\\Wine\\\\AppDefaults\\\\steamwebhelper.exe\\\\Mac Driver] 1700000000
        "EnableAppNap"="Y"

        [Software\\\\Wine\\\\AppDefaults\\\\SocialClubHelper.exe\\\\Mac Driver] 1700000000
        "EnableAppNap"="y"

        [Software\\\\Wine\\\\AppDefaults\\\\EpicWebHelper.exe\\\\Mac Driver] 1700000000
        "EnableAppNap"="N"
        """
        try Data(staleUserReg.utf8).write(to: bottleURL.appending(path: "user.reg"))

        let repairedDoc = Wine.launcherAppNapDefaults(bottle: bottle)
        let steamKey = "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper.exe\\Mac Driver]"
        let socialClubKey = "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\SocialClubHelper.exe\\Mac Driver]"
        #expect(repairedDoc.contains(steamKey))
        #expect(repairedDoc.contains(socialClubKey))
        #expect(repairedDoc.contains("\"EnableAppNap\"=\"N\""))
        #expect(!repairedDoc.contains("EpicWebHelper.exe"))
        #expect(!repairedDoc.contains("Battle.net Helper.exe"))
        #expect(!repairedDoc.contains("\"EnableAppNap\"=\"Y\""))
    }
}

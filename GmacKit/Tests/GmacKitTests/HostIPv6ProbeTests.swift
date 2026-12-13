//
//  HostIPv6ProbeTests.swift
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

@Suite("HostIPv6Probe and Steam IPv6 Mitigation Tests")
struct HostIPv6ProbeTests {
    private let tempRoot: URL

    init() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "ipv6_probe_tests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    @Test("IPv4-only network does not disable IPv6 and skips probing")
    func ipv4OnlySkipsProbe() {
        var probed = false
        let stack = HostNetworkStack(hasIPv4: true, hasGlobalIPv6: false, fingerprint: "en0:4:192.168.1.2")

        let disable = HostIPv6Probe.shouldDisableIPv6(stack: stack) {
            probed = true
            return false
        }

        #expect(!disable)
        #expect(!probed)
    }

    @Test("IPv6-only network never disables IPv6 and skips probing")
    func ipv6OnlyNeverDisables() {
        var probed = false
        let stack = HostNetworkStack(hasIPv4: false, hasGlobalIPv6: true, fingerprint: "en0:6:2001:db8::1")

        let disable = HostIPv6Probe.shouldDisableIPv6(stack: stack) {
            probed = true
            return false
        }

        #expect(!disable)
        #expect(!probed)
    }

    @Test("Dual-stack network with reachable IPv6 keeps IPv6 enabled")
    func dualStackReachableKeepsIPv6() {
        var probed = false
        let stack = HostNetworkStack(
            hasIPv4: true,
            hasGlobalIPv6: true,
            fingerprint: "en0:4:172.20.10.4|en0:6:2001:db8::4"
        )

        let disable = HostIPv6Probe.shouldDisableIPv6(stack: stack) {
            probed = true
            return true
        }

        #expect(probed)
        #expect(!disable)
    }

    @Test("Dual-stack network with blackholed IPv6 disables IPv6")
    func dualStackBlackholedDisablesIPv6() {
        var probed = false
        let stack = HostNetworkStack(
            hasIPv4: true,
            hasGlobalIPv6: true,
            fingerprint: "en0:4:192.168.1.2|en0:6:2001:db8::2"
        )

        let disable = HostIPv6Probe.shouldDisableIPv6(stack: stack) {
            probed = true
            return false
        }

        #expect(probed)
        #expect(disable)
    }

    @Test("clientArguments injects -noipv6 once for Steam when IPv6 is disabled")
    func clientArgumentsNoIPv6() {
        let steam = tempRoot.appending(path: "steam.exe")
        let game = tempRoot.appending(path: "Game.exe")

        #expect(
            SteamLauncher.clientArguments(for: steam, args: ["-silent"], fastBootstrap: false, disableIPv6: true)
                == ["-cef-force-gpu", "-no-cef-sandbox", "-noipv6", "-silent"]
        )
        #expect(
            SteamLauncher.clientArguments(
                for: steam, args: ["-NOIPv6", "-silent"], fastBootstrap: false, disableIPv6: true
            ) == ["-cef-force-gpu", "-no-cef-sandbox", "-NOIPv6", "-silent"]
        )
        #expect(
            SteamLauncher.clientArguments(for: steam, args: ["-shutdown"], fastBootstrap: false, disableIPv6: true)
                == ["-shutdown"]
        )
        #expect(
            SteamLauncher.clientArguments(for: game, args: ["-windowed"], fastBootstrap: false, disableIPv6: true)
                == ["-windowed"]
        )
    }

    @Test("ensureDownloadConfig transitions managed configs cleanly while preserving custom files")
    func ensureDownloadConfigTransitionsAndPreservesCustom() throws {
        let steamRoot = tempRoot.appending(path: "Steam-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: steamRoot, withIntermediateDirectories: true)
        let configURL = steamRoot.appending(path: "steam_dev.cfg")

        SteamLauncher.ensureDownloadConfig(steamRoot: steamRoot, disableIPv6: true)
        let first = try String(contentsOf: configURL, encoding: .utf8)
        #expect(first.contains("@nClientEnableIPv6ForHTTPPlatformWindows 0"))
        #expect(first.contains("@bDisableDualStackDownloads 1"))
        #expect(first.contains("@nClientDownloadEnableHTTP2PlatformWindows 0"))

        SteamLauncher.ensureDownloadConfig(steamRoot: steamRoot, disableIPv6: false)
        let second = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!second.contains("@nClientEnableIPv6ForHTTPPlatformWindows 0"))
        #expect(!second.contains("@bDisableDualStackDownloads 1"))
        #expect(second.contains("@cMaxInitialDownloadSources 15"))

        SteamLauncher.ensureDownloadConfig(steamRoot: steamRoot, disableIPv6: true)
        let third = try String(contentsOf: configURL, encoding: .utf8)
        #expect(third.contains("@nClientEnableIPv6ForHTTPPlatformWindows 0"))
        #expect(third.contains("@bDisableDualStackDownloads 1"))

        let customContent = "@nClientDownloadEnableHTTP2PlatformWindows 1\n// user override\n"
        try Data(customContent.utf8).write(to: configURL)
        SteamLauncher.ensureDownloadConfig(steamRoot: steamRoot, disableIPv6: false)
        SteamLauncher.ensureDownloadConfig(steamRoot: steamRoot, disableIPv6: true)
        let preserved = try String(contentsOf: configURL, encoding: .utf8)
        #expect(preserved == customContent)
    }
}

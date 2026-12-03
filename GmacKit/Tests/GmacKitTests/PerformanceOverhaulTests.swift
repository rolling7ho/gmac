//
//  PerformanceOverhaulTests.swift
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

import AppKit
import Foundation
@testable import GmacKit
import Testing

@Suite("Performance overhaul benchmarks and regressions")
struct PerformanceOverhaulTests {
    @Test("256x256 bottom-up bitmap renders accurately and quickly")
    func bitmap256BottomUpCorrectnessAndSpeed() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "gmac_bmp_bench_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let width = 256
        let height = 256
        var data = createBitmapInfoHeaderWithColorTable(
            width: Int32(width),
            height: Int32(height * 2),
            bitCount: 32,
            clrUsed: 0
        )
        data.append(contentsOf: makeQuadrantBGRA(width: width, height: height))

        let fileURL = tempDir.appending(path: "render256.bin")
        try data.write(to: fileURL)
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        let header = BitmapInfoHeader(handle: handle, offset: 0)
        var rendered: NSImage?
        let elapsed = ContinuousClock().measure {
            for _ in 0 ..< 5 {
                rendered = header.renderBitmap(handle: handle, offset: 40)
            }
        }
        print("BENCHMARK BitmapRender256x5: \(elapsed)")

        let cgImage = try #require(rendered?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(cgImage.width == width)
        #expect(cgImage.height == height)
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let topLeft = try #require(rep.colorAt(x: 0, y: 0))
        #expect(Int(round(topLeft.greenComponent * 255)) == 255)
        let bottomRight = try #require(rep.colorAt(x: width - 1, y: height - 1))
        #expect(Int(round(bottomRight.redComponent * 255)) == 255)
    }

    @Test("enumerateDownloads caches unchanged manifests and invalidates on update")
    func enumerateDownloadsCacheAndSpeed() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "gmac_dl_bench_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let steamApps = try createSyntheticDownloadBottle(at: tempDir, manifestCount: 100)
        let clock = ContinuousClock()
        var coldResult: [SteamDownloadInfo] = []
        let coldElapsed = clock.measure {
            coldResult = SteamLibrary.enumerateDownloads(bottleURL: tempDir)
        }
        #expect(coldResult.count == 1)
        #expect(coldResult.first?.appId == 10_000)

        var warmResult: [SteamDownloadInfo] = []
        let warmElapsed = clock.measure {
            for _ in 0 ..< 20 {
                warmResult = SteamLibrary.enumerateDownloads(bottleURL: tempDir)
            }
        }
        #expect(warmResult == coldResult)
        print("BENCHMARK EnumerateDownloads100 cold=\(coldElapsed) warm20x=\(warmElapsed)")

        let updated = makeManifest(appId: 10_000, stateFlags: 1_026, downloaded: 900, total: 1_000)
        try updated.write(to: steamApps.appending(path: "appmanifest_10000.acf"), atomically: false, encoding: .utf8)
        let refreshed = SteamLibrary.enumerateDownloads(bottleURL: tempDir)
        #expect(refreshed.first?.bytesDownloaded == 900)
    }

    @Test("SteamArtworkIndex scoped appIDs skips unrelated cache folders")
    func steamArtworkIndexScopedSkipsUnrelated() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "gmac_art_bench_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let cacheDir = tempRoot.appending(path: "appcache/librarycache")
        for index in 0 ..< 250 {
            let appDir = cacheDir.appending(path: "\(20_000 + index)")
            try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
            try Data([0xFF, 0xD8, 0xFF]).write(to: appDir.appending(path: "header.jpg"))
        }

        var scoped: SteamArtworkIndex?
        let elapsed = ContinuousClock().measure {
            scoped = SteamArtworkIndex(steamRoot: tempRoot, appIDs: [20_005, 20_042])
        }
        #expect(scoped?.artworkURL(appID: 20_005)?.lastPathComponent == "header.jpg")
        #expect(scoped?.artworkURL(appID: 20_042)?.lastPathComponent == "header.jpg")
        #expect(scoped?.artworkURL(appID: 20_001) == nil)
        print("BENCHMARK ScopedArtworkIndex250x2: \(elapsed)")
    }

    private func makeQuadrantBGRA(width: Int, height: Int) -> [UInt8] {
        var pixelBytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height {
            for col in 0 ..< width {
                let offset = (row * width + col) * 4
                let isTopHalf = row >= height / 2
                let isLeftHalf = col < width / 2
                pixelBytes[offset] = (!isTopHalf && isLeftHalf) || (isTopHalf && !isLeftHalf) ? 0xFF : 0x00
                pixelBytes[offset + 1] = isTopHalf ? 0xFF : 0x00
                pixelBytes[offset + 2] = !isLeftHalf ? 0xFF : 0x00
                pixelBytes[offset + 3] = 0xFF
            }
        }
        return pixelBytes
    }

    private func createSyntheticDownloadBottle(at tempDir: URL, manifestCount: Int) throws -> URL {
        let steamRoot = tempDir.appending(path: "drive_c")
            .appending(path: "Program Files (x86)").appending(path: "Steam")
        let steamApps = steamRoot.appending(path: "steamapps")
        try FileManager.default.createDirectory(at: steamApps, withIntermediateDirectories: true)
        try Data().write(to: steamRoot.appending(path: "steam.exe"))

        for index in 0 ..< manifestCount {
            let appId = 10_000 + index
            let stateFlags = index == 0 ? 1_026 : 4
            let downloaded = index == 0 ? 500 : 1_000
            let manifest = makeManifest(appId: appId, stateFlags: stateFlags, downloaded: downloaded, total: 1_000)
            try manifest.write(
                to: steamApps.appending(path: "appmanifest_\(appId).acf"),
                atomically: true,
                encoding: .utf8
            )
        }
        return steamApps
    }

    private func makeManifest(appId: Int, stateFlags: Int, downloaded: Int, total: Int) -> String {
        """
        "AppState"
        {
            "appid" "\(appId)"
            "name" "Game \(appId)"
            "StateFlags" "\(stateFlags)"
            "installdir" "Game\(appId)"
            "BytesDownloaded" "\(downloaded)"
            "BytesToDownload" "\(total)"
        }
        """
    }
}

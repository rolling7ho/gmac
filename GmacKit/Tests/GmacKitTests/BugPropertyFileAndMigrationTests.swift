//
//  BugPropertyFileAndMigrationTests.swift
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

@Suite("Bug Regression Properties: Filesystem and Migration")
struct BugPropertyFileAndMigrationTests {
    @Test("URL.updateParentBottle replaces only the leading bottle prefix")
    func updateParentBottlePrefixOnly() {
        checkProperty(
            PropertyConfig("URL.updateParentBottle leading prefix", seed: 0x5550_4201),
            generate: { generateBottleURLCase(&$0) },
            verify: { sample in
                let oldURL = URL(filePath: "/Bottles/\(sample.oldName)")
                let newURL = URL(filePath: "/Bottles/\(sample.newName)")
                let nested = oldURL.appending(path: "drive_c/\(sample.oldName)/\(sample.leaf)")
                let updated = nested.updateParentBottle(old: oldURL, new: newURL)
                let expected = "/Bottles/\(sample.newName)/drive_c/\(sample.oldName)/\(sample.leaf)"
                try requireProperty(updated.path(percentEncoded: false) == expected, "Updated path mismatch")
                let outside = URL(filePath: "/Other/\(sample.oldName)/\(sample.leaf)")
                try requireProperty(
                    outside.updateParentBottle(old: oldURL, new: newURL) == outside,
                    "Outside URL was unexpectedly rewritten"
                )
            }
        )
    }

    @Test("Bottle.discoverInstalledExecutables finds case-insensitive .exe files and skips ClickOnce")
    func discoverInstalledExecutablesCaseInsensitive() {
        checkProperty(
            PropertyConfig("Bottle.discoverInstalledExecutables", seed: 0x4558_4502, iterations: 30),
            generate: { generateExeDiscoveryCase(&$0) },
            verify: { try verifyExeDiscovery($0) }
        )
    }

    @Test("WineUserProfile.hasUserData ignores case-insensitive Temp directories")
    func userProfileTempCaseInsensitive() {
        checkProperty(
            PropertyConfig("WineUserProfile.hasUserData Temp check", seed: 0x544D_5003, iterations: 35),
            generate: { generateUserProfileCase(&$0) },
            verify: { try verifyUserProfileTemp($0) }
        )
    }

    @Test("FileManager installFile, replaceFile, and replaceDLLs handle symlinks, failures, and casing")
    func fileManagerSafetyProperties() {
        checkProperty(
            PropertyConfig("FileManager install/replace safety", seed: 0x464D_4704, iterations: 30),
            generate: { generateFileSafetyCase(&$0) },
            verify: { try verifyFileManagerSafety($0) }
        )
    }

    @Test("GmacWineInstaller preserves existing Libraries when tarball extraction fails")
    func runtimeInstallerAtomicFailureSafety() {
        checkProperty(
            PropertyConfig("GmacWineInstaller atomic extraction", seed: 0x5441_5205, iterations: 10),
            generate: { generateCorruptInstallCase(&$0) },
            verify: { try verifyCorruptInstallerPreservesLibraries($0) }
        )
    }

    @Test("GPTKImporter.installNVAPIBridge repairs missing or broken unix symlinks without losing backup")
    func nvapiBridgeSymlinkRepair() {
        checkProperty(
            PropertyConfig("GPTKImporter NVAPI symlink repair", seed: 0x4E56_4106, iterations: 20),
            generate: { PropGen.pick(from: NVAPIBrokenMode.allCases, using: &$0) },
            verify: { try verifyNVAPIRepair(mode: $0) }
        )
    }

    @Test("WhiskyBuildMigration moves contents, leaves Apple bookkeeping, and replaces dangling targets")
    func whiskyBuildMigrationMoveAndRewrite() {
        checkProperty(
            PropertyConfig("WhiskyBuildMigration container move", seed: 0x4D49_4707, iterations: 20),
            generate: { generateMigrationCase(&$0) },
            verify: { try verifyWhiskyBuildMigration($0) }
        )
    }
}

private struct BottleURLCase {
    let oldName: String
    let newName: String
    let leaf: String
}

private func generateBottleURLCase(_ rng: inout SeededRNG) -> BottleURLCase {
    BottleURLCase(
        oldName: "Old_" + PropGen.asciiString(lengthRange: 3 ... 7, using: &rng),
        newName: "New_" + PropGen.asciiString(lengthRange: 3 ... 7, using: &rng),
        leaf: PropGen.executableName(using: &rng)
    )
}

private struct ExeDiscoveryCase {
    let validNames: [String]
    let nonExeNames: [String]
    let clickOnceName: String
    let useX86Folder: Bool
}

private func generateExeDiscoveryCase(_ rng: inout SeededRNG) -> ExeDiscoveryCase {
    let validCount = PropGen.int(in: 1 ... 4, using: &rng)
    let validNames = (0 ..< validCount).map { idx in
        "app\(idx)_\(PropGen.asciiString(lengthRange: 2 ... 5, using: &rng)).\(PropGen.randomCase("exe", using: &rng))"
    }
    return ExeDiscoveryCase(
        validNames: validNames,
        nonExeNames: ["readme.txt", "data.bin", "library.dll"],
        clickOnceName: "cache_\(PropGen.asciiString(lengthRange: 2 ... 4, using: &rng)).EXE",
        useX86Folder: PropGen.bool(&rng)
    )
}

private func verifyExeDiscovery(_ sample: ExeDiscoveryCase) throws {
    let rawRoot = FileManager.default.temporaryDirectory.appending(path: "prop-exe-\(UUID().uuidString)")
    let rawDriveC = rawRoot.appending(path: "drive_c")
    try FileManager.default.createDirectory(at: rawDriveC, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: rawRoot) }

    let driveC: URL = if let resolved = realpath(rawDriveC.path(percentEncoded: false), nil) {
        {
            defer { free(resolved) }
            return URL(filePath: String(cString: resolved))
        }()
    } else {
        rawDriveC
    }
    defer { try? FileManager.default.removeItem(at: driveC.deletingLastPathComponent()) }
    let programFolder = sample.useX86Folder ? "Program Files (x86)" : "Program Files"
    let gameDir = driveC.appending(path: "\(programFolder)/TestGame")
    let clickOnceDir = driveC.appending(path: "\(programFolder)/Apps/2.0/Cache")
    try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: clickOnceDir, withIntermediateDirectories: true)

    for name in sample.validNames {
        try Data("MZ".utf8).write(to: gameDir.appending(path: name))
    }
    for name in sample.nonExeNames {
        try Data("data".utf8).write(to: gameDir.appending(path: name))
    }
    try Data("MZ".utf8).write(to: clickOnceDir.appending(path: sample.clickOnceName))
    let blocked = gameDir.appending(path: "blocked.exe")
    try Data("MZ".utf8).write(to: blocked)

    let foundNames = Set(
        Bottle.discoverInstalledExecutables(driveC: driveC, blocklist: [blocked]).map(\.lastPathComponent)
    )
    for name in sample.validNames {
        try requireProperty(foundNames.contains(name), "Missed executable \(name)")
    }
    for name in sample.nonExeNames {
        try requireProperty(!foundNames.contains(name), "Unexpected non-exe \(name)")
    }
    try requireProperty(!foundNames.contains(sample.clickOnceName), "Included ClickOnce exe")
    try requireProperty(!foundNames.contains("blocked.exe"), "Included blocklisted exe")
}

private struct UserProfileCase {
    let tempSegment: String
    let parentSegment: String
    let scratchName: String
    let realDataName: String
}

private func generateUserProfileCase(_ rng: inout SeededRNG) -> UserProfileCase {
    UserProfileCase(
        tempSegment: PropGen.randomCase("temp", using: &rng),
        parentSegment: PropGen.asciiString(lengthRange: 3 ... 6, using: &rng),
        scratchName: PropGen.asciiString(lengthRange: 3 ... 8, using: &rng) + ".tmp",
        realDataName: PropGen.asciiString(lengthRange: 3 ... 8, using: &rng) + ".sav"
    )
}

private func verifyUserProfileTemp(_ sample: UserProfileCase) throws {
    let profile = FileManager.default.temporaryDirectory.appending(path: "prop-prof-\(UUID().uuidString)")
    let tempDir = profile.appending(path: "AppData/\(sample.parentSegment)/\(sample.tempSegment)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: profile) }

    try Data("scratch".utf8).write(to: tempDir.appending(path: sample.scratchName))
    try requireProperty(!WineUserProfile.hasUserData(profile), "Temp-only profile reported user data")
    let saveDir = profile.appending(path: "Documents")
    try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
    try Data("save".utf8).write(to: saveDir.appending(path: sample.realDataName))
    try requireProperty(WineUserProfile.hasUserData(profile), "Profile with save file reported no user data")
}

private struct FileSafetyCase {
    let payload: Data
    let keepBytes: Data
    let dllExt: String
}

private func generateFileSafetyCase(_ rng: inout SeededRNG) -> FileSafetyCase {
    FileSafetyCase(
        payload: Data(PropGen.asciiString(lengthRange: 8 ... 32, using: &rng).utf8),
        keepBytes: Data(PropGen.asciiString(lengthRange: 8 ... 32, using: &rng).utf8),
        dllExt: PropGen.randomCase("dll", using: &rng)
    )
}

private func verifyFileManagerSafety(_ sample: FileSafetyCase) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "prop-fm-\(UUID().uuidString)")
    let srcDir = root.appending(path: "src")
    let dstDir = root.appending(path: "dst")
    try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: dstDir, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }

    let source = root.appending(path: "source.dll")
    try sample.payload.write(to: source)
    let dangling = root.appending(path: "dangling.dll")
    try fileManager.createSymbolicLink(atPath: dangling.path(percentEncoded: false), withDestinationPath: "missing.dll")
    try fileManager.installFile(at: dangling, from: source)
    let actualDangling = try Data(contentsOf: dangling)
    try requireProperty(actualDangling == sample.payload, "installFile over dangling symlink failed")

    let original = root.appending(path: "original.dll")
    try sample.keepBytes.write(to: original)
    let missing = root.appending(path: "absent.dll")
    for backupFlag in [false, true] {
        var threw = false
        do {
            try fileManager.replaceFile(at: original, with: missing, makeOriginalCopy: backupFlag)
        } catch {
            threw = true
        }
        try requireProperty(threw, "replaceFile did not throw on missing source")
        let actualOriginal = try Data(contentsOf: original)
        try requireProperty(actualOriginal == sample.keepBytes, "replaceFile corrupted original")
    }

    let dllName = "dxgi.\(sample.dllExt)"
    try sample.payload.write(to: srcDir.appending(path: dllName))
    try sample.payload.write(to: srcDir.appending(path: "notes.txt"))
    try sample.keepBytes.write(to: dstDir.appending(path: dllName))
    try sample.keepBytes.write(to: dstDir.appending(path: "notes.txt"))
    try fileManager.replaceDLLs(in: dstDir, withContentsIn: srcDir, makeOriginalCopy: false)
    let actualDLL = try Data(contentsOf: dstDir.appending(path: dllName))
    try requireProperty(actualDLL == sample.payload, "DLL replacement did not copy matching extension")
    let actualNotes = try Data(contentsOf: dstDir.appending(path: "notes.txt"))
    try requireProperty(actualNotes == sample.keepBytes, "Non-DLL file was modified")
}

private struct CorruptInstallCase {
    let markerName: String
    let markerBytes: Data
    let corruptTarBytes: Data
}

private func generateCorruptInstallCase(_ rng: inout SeededRNG) -> CorruptInstallCase {
    let markerName = PropGen.asciiString(lengthRange: 4 ... 10, using: &rng) + ".txt"
    let markerBytes = Data(PropGen.asciiString(lengthRange: 8 ... 24, using: &rng).utf8)
    let junkLen = PropGen.int(in: 8 ... 48, using: &rng)
    let corruptTarBytes = Data((0 ..< junkLen).map { _ in UInt8(PropGen.int(in: 32 ... 122, using: &rng)) })
    return CorruptInstallCase(markerName: markerName, markerBytes: markerBytes, corruptTarBytes: corruptTarBytes)
}

private func verifyCorruptInstallerPreservesLibraries(_ sample: CorruptInstallCase) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "prop-inst-\(UUID().uuidString)")
    let dest = root.appending(path: "dest")
    let marker = dest.appending(path: "Libraries/\(sample.markerName)")
    try fileManager.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try sample.markerBytes.write(to: marker)
    defer { try? fileManager.removeItem(at: root) }

    let badTar = root.appending(path: "bad.tar.gz")
    try sample.corruptTarBytes.write(to: badTar)
    var threw = false
    do {
        try GmacWineInstaller.install(tarball: badTar, into: dest)
    } catch {
        threw = true
    }
    try requireProperty(threw, "Corrupt tarball unexpectedly succeeded")
    let actualMarker = try Data(contentsOf: marker)
    try requireProperty(actualMarker == sample.markerBytes, "Existing runtime marker modified")
    let entries = try fileManager.contentsOfDirectory(atPath: dest.path(percentEncoded: false))
    try requireProperty(!entries.contains { $0.hasPrefix(".Libraries-staging-") }, "Staging directory leaked")
}

private enum NVAPIBrokenMode: CaseIterable {
    case missingSymlink, wrongTargetSymlink, danglingRegularFile
}

private func verifyNVAPIRepair(mode: NVAPIBrokenMode) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appending(path: "prop-nvapi-\(UUID().uuidString)")
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }

    let store = root.appending(path: "store")
    let storePE = store.appending(path: "lib/wine/x86_64-windows")
    try fileManager.createDirectory(at: storePE, withIntermediateDirectories: true)
    try Data("apple nvapi".utf8).write(to: storePE.appending(path: GPTKImporter.nvapiBridgeName))

    let folder = root.appending(path: "Libraries")
    let treePE = folder.appending(path: "Wine/lib/wine/x86_64-windows")
    try fileManager.createDirectory(at: treePE, withIntermediateDirectories: true)
    try Data("wine placeholder".utf8).write(to: treePE.appending(path: GPTKImporter.nvapiBridgeName))

    try GPTKImporter.installNVAPIBridge(intoLibraryFolder: folder, usingStore: store)
    let link = GPTKImporter.nvapiBridgeUnixLink(inLibraryFolder: folder)
    try fileManager.removeItem(at: link)
    switch mode {
    case .missingSymlink: break
    case .wrongTargetSymlink:
        try fileManager.createSymbolicLink(atPath: link.path(percentEncoded: false), withDestinationPath: "wrong.so")
    case .danglingRegularFile:
        try Data("stale".utf8).write(to: link)
    }

    try GPTKImporter.installNVAPIBridge(intoLibraryFolder: folder, usingStore: store)
    let target = try fileManager.destinationOfSymbolicLink(atPath: link.path(percentEncoded: false))
    try requireProperty(target == GPTKImporter.unixLinkDestination, "Unexpected symlink target \(target)")
    let backup = GPTKImporter.nvapiPlaceholderBackup(inLibraryFolder: folder)
    let actualBackup = try Data(contentsOf: backup)
    try requireProperty(actualBackup == Data("wine placeholder".utf8), "Backup overwritten")
}

private struct MigrationCase {
    let fileNames: [String]
    let appleBookkeeping: String
}

private func generateMigrationCase(_ rng: inout SeededRNG) -> MigrationCase {
    let count = PropGen.int(in: 1 ... 3, using: &rng)
    let files = (0 ..< count).map { "item_\($0)_\(PropGen.asciiString(lengthRange: 2 ... 5, using: &rng)).txt" }
    return MigrationCase(fileNames: files, appleBookkeeping: ".com.apple.containermanagerd.metadata.plist")
}

private func verifyWhiskyBuildMigration(_ sample: MigrationCase) throws {
    let fileManager = FileManager.default
    let home = fileManager.temporaryDirectory.appending(path: "prop-mig-\(UUID().uuidString)")
    defer { try? fileManager.removeItem(at: home) }
    let suiteName = "gmac-prop-mig-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let (oldID, newID) = ("com.rolling7ho.Vodka", "com.rolling7ho.Gmac")
    let locations = WhiskyBuildMigration.Locations(home: home, oldIdentifier: oldID, newIdentifier: newID)
    let oldContainer = locations.library.appending(path: "Containers/\(oldID)")
    let newContainer = locations.library.appending(path: "Containers/\(newID)")
    try fileManager.createDirectory(at: oldContainer, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: newContainer, withIntermediateDirectories: true)

    for name in sample.fileNames {
        try Data("payload-\(name)".utf8).write(to: oldContainer.appending(path: name))
        try fileManager.createSymbolicLink(
            atPath: newContainer.appending(path: name).path(percentEncoded: false),
            withDestinationPath: "dangling-target"
        )
    }
    try Data("apple".utf8).write(to: oldContainer.appending(path: sample.appleBookkeeping))

    let oldBottleURL = oldContainer.appending(path: "Bottles/Main")
    let plistData = try PropertyListSerialization.data(
        fromPropertyList: ["paths": [oldBottleURL.path(percentEncoded: false)]], format: .xml, options: 0
    )
    try plistData.write(to: oldContainer.appending(path: "BottleVM.plist"))

    let outcome = WhiskyBuildMigration.runIfNeeded(locations: locations, defaults: defaults) { _ in nil }
    try requireProperty(outcome == .migrated, "Unexpected migration outcome \(outcome)")
    for name in sample.fileNames {
        let moved = try Data(contentsOf: newContainer.appending(path: name))
        try requireProperty(moved == Data("payload-\(name)".utf8), "Moved content mismatch for \(name)")
    }
    let copiedApple = newContainer.appending(path: sample.appleBookkeeping).path(percentEncoded: false)
    try requireProperty(!fileManager.fileExists(atPath: copiedApple), "Apple bookkeeping copied to new container")
    let migratedPlist = try Data(contentsOf: newContainer.appending(path: "BottleVM.plist"))
    let decoded = try PropertyListSerialization.propertyList(from: migratedPlist, format: nil) as? [String: [String]]
    let rewrittenPath = decoded?["paths"]?.first ?? ""
    try requireProperty(rewrittenPath.contains(newID) && !rewrittenPath.contains(oldID), "Plist path not rewritten")
}

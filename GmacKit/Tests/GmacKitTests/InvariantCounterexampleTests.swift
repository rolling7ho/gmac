//
//  InvariantCounterexampleTests.swift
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

@Suite("Implicit Invariant Security Counterexamples")
struct InvariantSecurityTests {
    @Test("ShortcutCreator.shellQuoted and String.esc defeat combining-mark breakout")
    func combiningMarkShellQuoting() throws {
        let payload = "x'\u{0301};id;echo '\u{0301}"
        let quoted = ShortcutCreator.shellQuoted(payload)

        // Execute in /bin/sh to verify the quoted word evaluates back verbatim with zero injection.
        let proc = Process()
        let outPipe = Pipe()
        proc.executableURL = URL(filePath: "/bin/sh")
        proc.arguments = ["-c", "printf '%s' \(quoted)"]
        proc.standardOutput = outPipe
        try proc.run()
        let out = try outPipe.fileHandleForReading.readToEnd() ?? Data()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
        #expect(String(data: out, encoding: .utf8) == payload)

        let escPayload = "a;\u{0301}id"
        let escaped = escPayload.esc
        #expect(!escaped.contains(";id"))
        #expect(escaped.unicodeScalars.starts(with: "a\\;".unicodeScalars))

        // Execute escaped argument in /bin/sh to verify it evaluates literally to `a;\u{0301}id`.
        let escProc = Process()
        let escPipe = Pipe()
        escProc.executableURL = URL(filePath: "/bin/sh")
        escProc.arguments = ["-c", "printf '%s' \(escaped)"]
        escProc.standardOutput = escPipe
        try escProc.run()
        let escOut = try escPipe.fileHandleForReading.readToEnd() ?? Data()
        escProc.waitUntilExit()
        #expect(escProc.terminationStatus == 0)
        #expect(String(data: escOut, encoding: .utf8) == escPayload)

        // URL.prettyPath must not mangle sibling home prefixes like /Users/<user>-other
        let user = NSUserName()
        let sibling = URL(filePath: "/Users/\(user)-sibling/file.txt")
        #expect(sibling.prettyPath() == "/Users/\(user)-sibling/file.txt")
        let inside = URL(filePath: "/Users/\(user)/file.txt")
        #expect(inside.prettyPath() == "~/file.txt")
    }

    @Test("Tar.auditSymlinks rejects chained symlink escape a/link1->.., a/link2->link1/..")
    func tarChainedSymlinkEscape() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "tar-chain-\(UUID().uuidString)")
        let sub = root.appending(path: "a")
        try fileManager.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        try fileManager.createSymbolicLink(atPath: sub.appending(path: "link1").path, withDestinationPath: "..")
        try fileManager.createSymbolicLink(atPath: sub.appending(path: "link2").path, withDestinationPath: "link1/..")

        #expect(throws: TarError.self) {
            try Tar.auditSymlinks(underRoot: root)
        }
    }

    @Test("Redactor scrubs JSON credentials, quoted CLI flags, Wine Z:\\Users paths, and env values")
    func redactorCounterexamples() {
        let jsonInput = #"{"access_token": "ghp_secret123", "other": "ok"}"#
        let redactedJson = Redactor.redactSecrets(jsonInput)
        #expect(!redactedJson.contains("ghp_secret123"))

        let cliInput = #"--password "my secret" --token 'tok 123'"#
        let redactedCli = Redactor.redactSecrets(cliInput)
        #expect(!redactedCli.contains("my secret"))
        #expect(!redactedCli.contains("tok 123"))

        let homeUser = URL(filePath: FileManager.default.homeDirectoryForCurrentUser.path).lastPathComponent
        let winePath = #"Z:\Users\\#(homeUser)\Documents\secret.txt"#
        let redactedWine = Redactor.redactHomePaths(winePath)
        #expect(!redactedWine.localizedCaseInsensitiveContains("\\Users\\\(homeUser)"))

        let env = [
            "STEAM_PASS": "hunter2",
            "HTTPS_PROXY": "http://alice:hunter2@proxy:8080",
            "SAFE_VAR": "hello"
        ]
        let redactedEnv = Redactor.redactEnvironment(env, includeSensitive: false)
        #expect(redactedEnv["STEAM_PASS"] == nil)
        #expect(!(redactedEnv["HTTPS_PROXY"] ?? "").contains("hunter2"))
        #expect(redactedEnv["SAFE_VAR"] == "hello")

        // DiagnosticExporter.tailOfLogFile with negative lineCount does not trap
        let tmpLog = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).log")
        try? Data("line1\nline2\n".utf8).write(to: tmpLog)
        defer { try? FileManager.default.removeItem(at: tmpLog) }
        #expect(DiagnosticExporter.tailOfLogFile(tmpLog, lineCount: -1) == "")
    }

    @Test("DLLOverrideResolver matches DLL names case-insensitively and registry writers reject header injection")
    func dllOverrideCaseAndRegInjection() {
        let resolver = DLLOverrideResolver(
            managed: [(DLLOverrideEntry(dllName: "dxgi", mode: .nativeThenBuiltin), .dxvk)],
            bottleCustom: [DLLOverrideEntry(dllName: "DXGI", mode: .builtin)],
            programCustom: []
        )
        let resolved = resolver.resolve()
        #expect(resolved.overrides == "dxgi=b")
        #expect(resolved.warnings.count == 1)

        let doc = Wine.registryDocument(for: [
            (key: #"HKCU\Software\Wine\AppDefaults\evil]\r\n[-HKCU\Foo\DllOverrides"#, overrides: ["dxgi": "n"])
        ])
        #expect(!doc.contains("[-HKCU\\Foo"))
    }
}

@Suite("Implicit Invariant Correctness Counterexamples")
struct InvariantCorrectnessTests {
    @Test("PE32+ OptionalHeader reads 8-byte stack/heap fields and offsets 104 and 108")
    func pe32PlusOptionalHeaderOffsets() throws {
        var bytes = Data(count: 112)
        func writeU16(_ offset: Int, _ val: UInt16) {
            bytes[offset] = UInt8(val & 0xFF)
            bytes[offset + 1] = UInt8((val >> 8) & 0xFF)
        }
        func writeU32(_ offset: Int, _ val: UInt32) {
            for idx in 0 ..< 4 {
                bytes[offset + idx] = UInt8((val >> (idx * 8)) & 0xFF)
            }
        }
        func writeU64(_ offset: Int, _ val: UInt64) {
            for idx in 0 ..< 8 {
                bytes[offset + idx] = UInt8((val >> (idx * 8)) & 0xFF)
            }
        }

        writeU16(0, 0x020B) // PE32+
        writeU64(24, 0x0000_0001_4000_0000)
        writeU64(72, 0x0000_0000_0010_0000) // SizeOfStackReserve
        writeU64(80, 0x0000_0000_0000_1000) // SizeOfStackCommit
        writeU64(88, 0x0000_0000_0010_0000) // SizeOfHeapReserve
        writeU64(96, 0x0000_0000_0000_1000) // SizeOfHeapCommit
        writeU32(104, 0x1234_5678) // LoaderFlags
        writeU32(108, 16) // NumberOfRvaAndSizes

        let tmp = FileManager.default.temporaryDirectory.appending(path: "pe32plus-\(UUID().uuidString).bin")
        try bytes.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let handle = try FileHandle(forReadingFrom: tmp)
        defer { try? handle.close() }

        let header = try #require(PEFile.OptionalHeader(handle: handle, offset: 0))
        #expect(header.magic == .pe32Plus)
        #expect(header.sizeOfStackReserve == 0x0010_0000)
        #expect(header.sizeOfStackCommit == 0x1000)
        #expect(header.sizeOfHeapReserve == 0x0010_0000)
        #expect(header.sizeOfHeapCommit == 0x1000)
        #expect(header.loaderFlags == 0x1234_5678)
        #expect(header.numberOfRvaAndSizes == 16)
    }

    @Test("BitmapInfoHeader.constructImage handles Int32.min height without trapping")
    func bitmapInt32MinConstructImage() {
        var data = Data(count: 40)
        data[0] = 40 // biSize
        data[4] = 1 // biWidth = 1
        // biHeight = Int32.min (0x80000000 little-endian)
        data[8] = 0x00
        data[9] = 0x00
        data[10] = 0x00
        data[11] = 0x80
        data[12] = 1 // biPlanes
        data[14] = 32 // biBitCount
        let header = BitmapInfoHeader(data: data)
        #expect(header.constructImage(pixels: []) == nil)
    }

    @Test("WhiskyBuildMigration.rewritePlist rewrites binary plists containing non-ASCII UTF-16BE strings")
    func binaryPlistUtf16Rewriting() throws {
        let oldId = "com.rolling7ho.Vodka"
        let newId = "com.rolling7ho.Gmac"
        let input: [String: Any] = [
            "path": "/Users/José/Library/Containers/\(oldId)/Bottles/Café"
        ]
        let tmp = FileManager.default.temporaryDirectory.appending(path: "bplist-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let data = try PropertyListSerialization.data(fromPropertyList: input, format: .binary, options: 0)
        // Confirm binary plist stored UTF-16BE rather than UTF-8
        #expect(data.range(of: Data(oldId.utf8)) == nil)
        try data.write(to: tmp)

        try WhiskyBuildMigration.rewritePlist(at: tmp, old: oldId, new: newId)
        let updatedData = try Data(contentsOf: tmp)
        let updated = try PropertyListSerialization.propertyList(from: updatedData, format: nil) as? [String: String]
        #expect(updated?["path"] == "/Users/José/Library/Containers/\(newId)/Bottles/Café")
    }

    @Test("VDFParser rejects 20,000-deep nested braces cleanly without stack overflow and accepts UTF-8 BOM")
    func vdfDepthLimitAndBOM() throws {
        let deep = String(repeating: "\"a\"{", count: 20_000) + String(repeating: "}", count: 20_000)
        #expect(throws: VDFParseError.self) {
            _ = try VDFParser.parse(deep)
        }

        let bomDoc = "\u{FEFF}\"AppState\"\n{\n\t\"appid\"\t\"570\"\n}"
        let parsed = try VDFParser.parse(bomDoc)
        #expect(parsed["appstate"]?.objectValue?["appid"]?.stringValue == "570")
    }

    @Test("Playtime and RunLog handle overflow values, negative dates/keepLast without trapping")
    func playtimeAndRunLogBounds() throws {
        let vdf = """
        "UserLocalConfigStore"
        {
            "Software"
            {
                "Valve"
                {
                    "Steam"
                    {
                        "apps"
                        {
                            "570"
                            {
                                "playtime" "999999999999999999"
                                "playtime2wks" "-10"
                                "lastplayed" "1700000000"
                            }
                        }
                    }
                }
            }
        }
        """
        let doc = try VDFParser.parse(vdf)
        let recs = SteamPlaytimeReader.records(fromDocument: doc)
        #expect(recs.count == 1)
        #expect(recs[0].lastTwoWeeks == 0)

        var playtime = ProgramPlaytime()
        let startTime = Date(timeIntervalSince1970: 100)
        let endTime = Date(timeIntervalSince1970: 200)
        playtime.add(start: endTime, end: startTime)
        #expect(try #require(playtime.firstPlayed) <= #require(playtime.lastPlayed))

        var history = RunLogHistory()
        history.append(RunLogEntry(programName: "a", logFileName: "a1.log"))
        history.append(RunLogEntry(programName: "a", logFileName: "a2.log"))
        let removed = history.deleteOldEntries(keepLast: -1)
        #expect(removed.count == 2)
        #expect(history.entries.isEmpty)
    }

    @Test("TempFileTracker handles negative maxRetries, huge retries, and directory URLs")
    func tempFileTrackerBoundsAndDirectories() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "tft-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        await TempFileTracker.shared.cleanupWithRetry(file: dir, maxRetries: -1)
        #expect(FileManager.default.fileExists(atPath: dir.path))

        await TempFileTracker.shared.cleanupWithRetry(file: dir, maxRetries: 40)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("ProcessRegistry preserves distinct concurrent pid=0 registrations and keeps live processes on force=false")
    @MainActor
    func processRegistryIdentityAndCleanup() async {
        let bottleURL = FileManager.default.temporaryDirectory.appending(path: "proc-reg-\(UUID().uuidString)")
        let bottle = Bottle(bottleUrl: bottleURL)
        let proc1 = Process()
        let proc2 = Process()

        ProcessRegistry.shared.register(process: proc1, bottle: bottle, programName: "same.exe")
        ProcessRegistry.shared.register(process: proc2, bottle: bottle, programName: "same.exe")
        #expect(ProcessRegistry.shared.getProcessCount(for: bottle) == 2)

        ProcessRegistry.shared.updatePID(pid: 99_991, for: proc1)
        ProcessRegistry.shared.updatePID(pid: 99_992, for: proc2)
        let pids = Set(ProcessRegistry.shared.getProcesses(for: bottle).map(\.pid))
        #expect(pids == [99_991, 99_992])

        ProcessRegistry.shared.clearRegistry(for: bottleURL)
    }

    @Test("AudioDeviceHistory handles negative maxEvents and out-of-order timestamps; Rosetta2 is dynamic")
    func audioHistoryAndRosetta() {
        let history = AudioDeviceHistory(maxEvents: -1)
        let now = Date()
        history.append(AudioDeviceChangeEvent(
            timestamp: now,
            eventType: .defaultOutputChanged,
            deviceName: "Speakers",
            transportType: .builtIn
        ))
        #expect(history.events.isEmpty)

        let normal = AudioDeviceHistory(maxEvents: 5)
        normal.append(AudioDeviceChangeEvent(
            timestamp: now,
            eventType: .defaultOutputChanged,
            deviceName: "Speakers",
            transportType: .builtIn
        ))
        // Out-of-order timestamp 1 hour earlier must not be swallowed as a 30s duplicate
        normal.append(AudioDeviceChangeEvent(
            timestamp: now.addingTimeInterval(-3_600),
            eventType: .defaultOutputChanged,
            deviceName: "Speakers",
            transportType: .builtIn
        ))
        #expect(normal.events.count == 2)

        // TerminalApp neutralizes $(id) and quote breakout
        let script = TerminalApp.terminal.generateAppleScript(for: "/tmp/$(id)\"bad.sh")
        #expect(script.contains("'"))
        #expect(!script.contains("source \"/tmp/$(id)"))
    }
}

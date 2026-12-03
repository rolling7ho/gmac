//
//  HostProcessInspector.swift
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

import Darwin
import Foundation

/// Reads running host processes directly via Darwin `libproc` and `sysctl`
/// (`KERN_PROCARGS2`), avoiding `/bin/ps` subprocess forks on polling paths.
public enum HostProcessInspector {
    struct Entry: Sendable {
        let pid: Int32
        let execPath: String
        let argv0: String
        let commandLine: String
        let winePrefix: String?
    }

    private static let cache = SnapshotCache()
    /// Default snapshot cache lifetime in seconds.
    public static let defaultTTL: TimeInterval = 0.25

    /// Returns a recent snapshot of all readable host processes.
    static func snapshot(maxAge: TimeInterval = defaultTTL) -> [Entry] {
        if let cached = cache.entries(youngerThan: maxAge) {
            return cached
        }
        let fresh = readAllProcesses()
        cache.store(fresh)
        return fresh
    }

    /// Returns whether any `wineserver` process is currently running on the host.
    public static func hasRunningWineserver(maxAge: TimeInterval = defaultTTL) -> Bool {
        snapshot(maxAge: maxAge).contains { isWineserverEntry($0) }
    }

    /// Determines whether `wineserver` is running for `bottleURL` from `KERN_PROCARGS2`
    /// `WINEPREFIX` metadata, returning `nil` only when a running `wineserver` has an
    /// unreadable `WINEPREFIX` and requires a `wineserver -k0` fallback check.
    public static func hasRunningWineserver(
        inBottleAt bottleURL: URL,
        maxAge: TimeInterval = defaultTTL
    ) -> Bool? {
        let servers = snapshot(maxAge: maxAge).filter { isWineserverEntry($0) }
        guard !servers.isEmpty else {
            return false
        }
        let target = canonicalPath(bottleURL)
        var sawUnknownPrefix = false
        for server in servers {
            guard let rawPrefix = server.winePrefix, !rawPrefix.isEmpty else {
                sawUnknownPrefix = true
                continue
            }
            if canonicalPath(URL(filePath: rawPrefix)) == target {
                return true
            }
        }
        return sawUnknownPrefix ? nil : false
    }

    /// Determines whether a Windows executable named `imageName` (for example `steam.exe`)
    /// is running inside `bottleURL` (or across any bottle when `bottleURL` is `nil`),
    /// returning `nil` only if a matching image exists whose `WINEPREFIX` could not be read.
    public static func isProcessRunning(
        imageName: String,
        inBottleAt bottleURL: URL?,
        maxAge: TimeInterval = defaultTTL
    ) -> Bool? {
        let lowerTarget = imageName.lowercased()
        let matchingImages = snapshot(maxAge: maxAge).filter { entry in
            let image = entry.argv0.split(separator: "\\").last ?? Substring(entry.argv0)
            return image.lowercased() == lowerTarget
        }
        guard !matchingImages.isEmpty else {
            return false
        }
        guard let bottleURL else {
            return true
        }
        let targetPrefix = canonicalPath(bottleURL)
        var sawUnknownPrefix = false
        for entry in matchingImages {
            guard let rawPrefix = entry.winePrefix, !rawPrefix.isEmpty else {
                sawUnknownPrefix = true
                continue
            }
            if canonicalPath(URL(filePath: rawPrefix)) == targetPrefix {
                return true
            }
        }
        return sawUnknownPrefix ? nil : false
    }

    private static func isWineserverEntry(_ entry: Entry) -> Bool {
        entry.execPath.hasSuffix("/wineserver") || entry.commandLine.contains("/bin/wineserver")
    }

    private static func canonicalPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// Reads all host PIDs and their `KERN_PROCARGS2` metadata in a single pass.
    static func readAllProcesses() -> [Entry] {
        let estimatedCount = proc_listallpids(nil, 0)
        if estimatedCount <= 0 {
            return []
        }

        // Allocate with headroom for new processes spawning mid-call.
        let pidCapacity = Int(estimatedCount) + 64
        var pids = [pid_t](repeating: 0, count: pidCapacity)
        let actualCount = pids.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return 0 }
            return proc_listallpids(base, Int32(buffer.count * MemoryLayout<pid_t>.stride))
        }
        if actualCount <= 0 {
            return []
        }

        let pidCount = Int(actualCount)
        var argMax: Int32 = 0
        var argMaxSize = MemoryLayout<Int32>.size
        var maxArgsMib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        if sysctl(&maxArgsMib, 2, &argMax, &argMaxSize, nil, 0) != 0 || argMax <= 0 {
            argMax = 262_144
        }

        let bufferSize = min(Int(argMax), 65_536)
        var rawBuffer = [UInt8](repeating: 0, count: bufferSize)
        var entries: [Entry] = []
        entries.reserveCapacity(pidCount)

        for index in 0 ..< pidCount {
            let pid = pids[index]
            guard pid > 0 else { continue }
            if let entry = readEntry(pid: pid, buffer: &rawBuffer) {
                entries.append(entry)
            }
        }
        return entries
    }

    private static let winePrefixEnvKey = Array("WINEPREFIX=".utf8)

    /// Extracts `execPath`, `argv[0]`, joined command line, and `WINEPREFIX` from `KERN_PROCARGS2`.
    private static func readEntry(pid: pid_t, buffer: inout [UInt8]) -> Entry? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        let result = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            sysctl(&mib, 3, ptr.baseAddress, &size, nil, 0)
        }
        guard result == 0, size > MemoryLayout<Int32>.size else {
            return nil
        }

        let argc = buffer.withUnsafeBytes { raw -> Int32 in
            raw.loadUnaligned(as: Int32.self)
        }
        guard argc > 0 else {
            return nil
        }

        var cursor = MemoryLayout<Int32>.size
        guard let execPath = readNullTerminatedUTF8(buffer: buffer, size: size, cursor: &cursor) else {
            return nil
        }
        skipNullBytes(buffer: buffer, size: size, cursor: &cursor)
        guard cursor < size else {
            return nil
        }

        let args = readArgv(buffer: buffer, size: size, argc: argc, cursor: &cursor)
        guard let argv0 = args.first else {
            return nil
        }
        let winePrefix = readWinePrefixEnv(buffer: buffer, size: size, cursor: &cursor)

        return Entry(
            pid: pid,
            execPath: execPath,
            argv0: argv0,
            commandLine: args.joined(separator: " "),
            winePrefix: winePrefix
        )
    }

    private static func readNullTerminatedUTF8(
        buffer: [UInt8],
        size: Int,
        cursor: inout Int
    ) -> String? {
        let start = cursor
        while cursor < size, buffer[cursor] != 0 {
            cursor += 1
        }
        return String(bytes: buffer[start ..< cursor], encoding: .utf8)
    }

    private static func skipNullBytes(buffer: [UInt8], size: Int, cursor: inout Int) {
        while cursor < size, buffer[cursor] == 0 {
            cursor += 1
        }
    }

    private static func readArgv(
        buffer: [UInt8],
        size: Int,
        argc: Int32,
        cursor: inout Int
    ) -> [String] {
        var args: [String] = []
        args.reserveCapacity(min(Int(argc), 16))
        var remaining = argc
        while remaining > 0, cursor < size {
            let start = cursor
            while cursor < size, buffer[cursor] != 0 {
                cursor += 1
            }
            if cursor > start, let text = String(bytes: buffer[start ..< cursor], encoding: .utf8) {
                args.append(text)
            }
            cursor += 1
            remaining -= 1
        }
        return args
    }

    private static func readWinePrefixEnv(
        buffer: [UInt8],
        size: Int,
        cursor: inout Int
    ) -> String? {
        let keyLen = winePrefixEnvKey.count
        while cursor < size {
            skipNullBytes(buffer: buffer, size: size, cursor: &cursor)
            guard cursor < size else { break }
            let start = cursor
            while cursor < size, buffer[cursor] != 0 {
                cursor += 1
            }
            let len = cursor - start
            if len > keyLen, buffer[start ..< (start + keyLen)].elementsEqual(winePrefixEnvKey) {
                return String(bytes: buffer[(start + keyLen) ..< cursor], encoding: .utf8)
            }
        }
        return nil
    }

    private final class SnapshotCache: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Entry] = []
        private var storedAt = Date.distantPast

        func entries(youngerThan maxAge: TimeInterval) -> [Entry]? {
            lock.lock()
            defer { lock.unlock() }
            guard Date().timeIntervalSince(storedAt) < maxAge else {
                return nil
            }
            return stored
        }

        func store(_ entries: [Entry]) {
            lock.lock()
            defer { lock.unlock() }
            stored = entries
            storedAt = Date()
        }
    }
}

extension HostProcessInspector {
    /// Background Wine system processes spawned automatically during `wineserver` boot.
    public static let wineSystemDaemons: Set<String> = [
        "services.exe",
        "winedevice.exe",
        "plugplay.exe",
        "svchost.exe",
        "rpcss.exe",
        "explorer.exe",
        "conhost.exe",
        "tabtip.exe"
    ]

    /// Returns the number of running Wine `.exe` processes on the host,
    /// optionally scoped to `bottleURL`.
    public static func runningWineExeCount(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> Int {
        countWineExes(inBottleAt: bottleURL, maxAge: maxAge, excluding: [])
    }

    /// Returns the number of running user/game Wine `.exe` processes on the host,
    /// excluding background Wine system daemons such as `services.exe` and `winedevice.exe`.
    public static func runningUserWineExeCount(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> Int {
        countWineExes(inBottleAt: bottleURL, maxAge: maxAge, excluding: wineSystemDaemons)
    }

    /// Returns the filenames (preserving case, sorted alphabetically) of running
    /// user/game Wine `.exe` processes on the host, excluding background Wine
    /// system daemons such as `services.exe` and `winedevice.exe`.
    public static func runningUserWineExeNames(
        inBottleAt bottleURL: URL? = nil,
        maxAge: TimeInterval = defaultTTL
    ) -> [String] {
        let names = wineExeImageNames(
            inBottleAt: bottleURL,
            maxAge: maxAge,
            excluding: wineSystemDaemons
        )
        return Array(Set(names)).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    /// Returns PIDs of running `steam.exe` and `steamwebhelper.exe` processes from the host snapshot.
    public static func steamProcessIDs(
        maxAge: TimeInterval = defaultTTL
    ) -> (steam: Set<pid_t>, webHelper: Set<pid_t>) {
        var steam: Set<pid_t> = []
        var webHelper: Set<pid_t> = []
        for entry in snapshot(maxAge: maxAge) {
            let lower = entry.argv0.lowercased()
            let image = lower.split { $0 == "\\" || $0 == "/" }.last ?? Substring(lower)
            if image == "steam.exe" {
                steam.insert(entry.pid)
            } else if image == "steamwebhelper.exe" {
                webHelper.insert(entry.pid)
            }
        }
        return (steam, webHelper)
    }

    private static func countWineExes(
        inBottleAt bottleURL: URL?,
        maxAge: TimeInterval,
        excluding ignoredImages: Set<String>
    ) -> Int {
        wineExeImageNames(
            inBottleAt: bottleURL,
            maxAge: maxAge,
            excluding: ignoredImages
        ).count
    }

    private static func wineExeImageNames(
        inBottleAt bottleURL: URL?,
        maxAge: TimeInterval,
        excluding ignoredImages: Set<String>
    ) -> [String] {
        let targetPrefix = bottleURL.map(canonicalPath)
        return snapshot(maxAge: maxAge).compactMap { entry in
            let lowerArgv0 = entry.argv0.lowercased()
            guard lowerArgv0.hasSuffix(".exe") else { return nil }
            let imageName = entry.argv0.split { $0 == "\\" || $0 == "/" }.last.map(String.init) ?? entry.argv0
            if !ignoredImages.isEmpty, ignoredImages.contains(imageName.lowercased()) {
                return nil
            }
            if let targetPrefix {
                guard let rawPrefix = entry.winePrefix, !rawPrefix.isEmpty,
                      canonicalPath(URL(filePath: rawPrefix)) == targetPrefix
                else {
                    return nil
                }
            }
            return imageName
        }
    }
}

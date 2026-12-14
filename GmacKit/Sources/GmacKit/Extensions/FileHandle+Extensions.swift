//
//  FileHandle+Extensions.swift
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
@preconcurrency import ObjectiveC
import os.log
import SemanticVersion

private final class WineLogCapRegistry: @unchecked Sendable {
    static let shared = WineLogCapRegistry()

    private struct State {
        var bytesWritten: Int64
        var didWriteTruncationMarker: Bool
    }

    private let lock = NSLock()
    private var states: [ObjectIdentifier: State] = [:]
    private nonisolated(unsafe) static var deinitObserverKey: UInt8 = 0

    private final class DeinitObserver {
        let onDeinit: () -> Void
        init(onDeinit: @escaping () -> Void) {
            self.onDeinit = onDeinit
        }

        deinit { onDeinit() }
    }

    private init() {}

    @discardableResult
    func write(_ data: Data, to handle: FileHandle) -> Bool {
        let key = ObjectIdentifier(handle)

        lock.lock()
        defer { lock.unlock() }

        attachDeinitObserverLockedIfNeeded(to: handle, key: key)

        var state = states[key] ?? State(
            bytesWritten: currentSizeBytes(for: handle),
            didWriteTruncationMarker: false
        )

        // Once truncation starts, discard further output without buffering.
        if state.didWriteTruncationMarker {
            // `state` isn't mutated in this branch, so writing it back to `states` would be redundant.
            return true
        }

        let maxBytes = Wine.maxLogFileBytes
        let markerData = Wine.logTruncationMarker.data(using: .utf8) ?? Data()
        let dataCap = max(0, maxBytes - Int64(markerData.count))

        if state.bytesWritten < dataCap {
            let remainingForData = dataCap - state.bytesWritten
            if Int64(data.count) <= remainingForData {
                writeData(data, to: handle)
                state.bytesWritten += Int64(data.count)
            } else {
                if remainingForData > 0 {
                    let prefix = data.prefix(Int(remainingForData))
                    writeData(prefix, to: handle)
                    state.bytesWritten += Int64(prefix.count)
                }
                writeTruncationMarkerIfPossible(markerData, maxBytes: maxBytes, state: &state, handle: handle)
            }
        } else {
            // We've hit the data budget; begin truncation and append the marker once.
            writeTruncationMarkerIfPossible(markerData, maxBytes: maxBytes, state: &state, handle: handle)
        }

        states[key] = state
        return state.didWriteTruncationMarker
    }

    func removeState(for handle: FileHandle) {
        removeState(forKey: ObjectIdentifier(handle))
    }

    private func removeState(forKey key: ObjectIdentifier) {
        lock.lock()
        defer { lock.unlock() }
        states.removeValue(forKey: key)
    }

    private func attachDeinitObserverLockedIfNeeded(to handle: FileHandle, key: ObjectIdentifier) {
        // Ensure state is cleared even if `closeWineLog()` is not called (for example on early returns or errors).
        if objc_getAssociatedObject(handle, &Self.deinitObserverKey) != nil { return }
        let observer = DeinitObserver { [weak self] in
            self?.removeState(forKey: key)
        }
        objc_setAssociatedObject(handle, &Self.deinitObserverKey, observer, .OBJC_ASSOCIATION_RETAIN)
    }

    private func currentSizeBytes(for handle: FileHandle) -> Int64 {
        do {
            // Ensures subsequent writes remain append-only.
            let offset = try handle.seekToEnd()
            return Int64(offset)
        } catch {
            Logger.wineKit.info("Failed to determine current file size; seekToEnd() threw: \(error)")
            // Fall back to `fstat` (doesn't require seeking) to avoid unnecessarily disabling logging.
            var fileStat = stat()
            if fstat(handle.fileDescriptor, &fileStat) == 0 {
                return Int64(fileStat.st_size)
            }

            // If we still can't determine the current size, assume the cap is already reached to avoid writing past it.
            return Wine.maxLogFileBytes
        }
    }

    private func writeData(_ data: Data, to handle: FileHandle) {
        do {
            try handle.write(contentsOf: data)
        } catch {
            Logger.wineKit.info("Failed to write log data: \(error)")
        }
    }

    private func writeTruncationMarkerIfPossible(
        _ markerData: Data,
        maxBytes: Int64,
        state: inout State,
        handle: FileHandle
    ) {
        guard !state.didWriteTruncationMarker else { return }
        let remainingTotal = maxBytes - state.bytesWritten
        if remainingTotal > 0 {
            let markerSlice = markerData.prefix(Int(remainingTotal))
            writeData(markerSlice, to: handle)
            state.bytesWritten += Int64(markerSlice.count)
        }
        state.didWriteTruncationMarker = true
    }
}

extension FileHandle {
    private enum Constants {
        /// Prevents extremely large environments from bloating logs while still providing useful diagnostics.
        static let maxEnvironmentKeysToLog = 200
    }

    func readBytes(at offset: UInt64, count: Int) -> Data? {
        guard count > 0 else {
            return Data()
        }
        do {
            try self.seek(toOffset: offset)
            return try self.read(upToCount: count)
        } catch {
            return nil
        }
    }

    func extract<T>(_ type: T.Type, offset: UInt64 = 0) -> T? {
        do {
            try self.seek(toOffset: offset)
            // A read straddling EOF returns fewer bytes than requested;
            // loading T from the short buffer would read out of bounds.
            if let data = try self.read(upToCount: MemoryLayout<T>.size),
               data.count >= MemoryLayout<T>.size {
                return data.withUnsafeBytes { $0.loadUnaligned(as: T.self) }
            } else {
                return nil
            }
        } catch {
            return nil
        }
    }

    func write(line: String) {
        do {
            guard let data = line.data(using: .utf8) else { return }
            try write(contentsOf: data)
        } catch {
            Logger.wineKit.info("Failed to write line: \(error)")
        }
    }

    /// Writes raw log bytes to a Gmac log file while enforcing the log size cap.
    ///
    /// Returns `true` once the per-file truncation cap has been reached.
    @discardableResult
    func writeWineLog(data: Data) -> Bool {
        WineLogCapRegistry.shared.write(data, to: self)
    }

    /// Writes a line to a Gmac log file while enforcing the log size cap.
    ///
    /// This method is thread-safe across concurrent stdout/stderr writers for the same file handle.
    /// Once the per-file cap is reached, additional output is discarded without buffering.
    /// A single truncation marker is appended once when truncation begins.
    func writeWineLog(line: String) {
        guard let data = line.data(using: .utf8) else { return }
        writeWineLog(data: data)
    }

    /// Closes a Gmac log file handle and clears any associated in-memory cap state.
    func closeWineLog() throws {
        defer {
            WineLogCapRegistry.shared.removeState(for: self)
        }
        try close()
    }

    func writeApplicationInfo() {
        var header = String()
        let macOSVersion = ProcessInfo.processInfo.operatingSystemVersion
        let macOSVersionString =
            "\(macOSVersion.majorVersion).\(macOSVersion.minorVersion).\(macOSVersion.patchVersion)"

        header += "Gmac Version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "")\n"
        header += "Date: \(ISO8601DateFormatter().string(from: Date.now))\n"
        header += "macOS Version: \(macOSVersionString)\n\n"
        writeWineLog(line: header)
    }

    func writeInfo(for process: Process) {
        var header = String()

        if let arguments = process.arguments {
            header += "Arguments: \(arguments.joined(separator: " "))\n\n"
        }

        if let environment = process.environment, !environment.isEmpty {
            // Avoid persisting raw environment values to logs (can contain secrets like tokens, API keys, etc.).
            let maxKeysToLog = Constants.maxEnvironmentKeysToLog
            let sortedKeys = environment.keys.sorted()
            let keysToLog = sortedKeys.prefix(maxKeysToLog)
            let keysDescription = keysToLog.joined(separator: ", ")
            header += "Environment (keys only):\n\(keysDescription)"
            if sortedKeys.count > maxKeysToLog {
                header += "\n... (\(sortedKeys.count - maxKeysToLog) more)"
            }
            header += "\n\n"
        }

        writeWineLog(line: header)
    }

    @MainActor
    func writeInfo(for bottle: Bottle) {
        var header = String()
        header += "Bottle Name: \(bottle.settings.name)\n"
        header += "Bottle URL: \(bottle.url.path)\n\n"

        if let version = GmacWineInstaller.gmacWineVersion() {
            header += "GmacWine Version: \(version.major).\(version.minor).\(version.patch)\n"
        }
        header += "Windows Version: \(bottle.settings.windowsVersion)\n"
        header += "Enhanced Sync: \(bottle.settings.enhancedSync)\n\n"

        header += "Metal HUD: \(bottle.settings.metalHud)\n"
        header += "Metal Trace: \(bottle.settings.metalTrace)\n\n"

        if bottle.settings.dxvk {
            header += "DXVK: \(bottle.settings.dxvk)\n"
            header += "DXVK Async: \(bottle.settings.dxvkAsync)\n"
            header += "DXVK HUD: \(bottle.settings.dxvkHud)\n\n"
        }

        writeWineLog(line: header)
    }
}

extension Data {
    func readLittleEndian<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, count - offset >= size else {
            return nil
        }
        return withUnsafeBytes { raw in
            T(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: T.self))
        }
    }

    func readBigEndian<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, count - offset >= size else {
            return nil
        }
        return withUnsafeBytes { raw in
            T(bigEndian: raw.loadUnaligned(fromByteOffset: offset, as: T.self))
        }
    }
}

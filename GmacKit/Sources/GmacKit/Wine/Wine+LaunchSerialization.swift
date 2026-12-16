//
//  Wine+LaunchSerialization.swift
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

@MainActor
private final class BottleLaunchLockState {
    static let shared = BottleLaunchLockState()

    private var lockedBottles: Set<URL> = []
    private var waiters: [URL: [CheckedContinuation<Void, Never>]] = [:]

    func acquire(for key: URL) async {
        if !lockedBottles.contains(key) {
            lockedBottles.insert(key)
            return
        }
        await withCheckedContinuation { continuation in
            waiters[key, default: []].append(continuation)
        }
    }

    func release(for key: URL) {
        if var queue = waiters[key], !queue.isEmpty {
            let next = queue.removeFirst()
            waiters[key] = queue.isEmpty ? nil : queue
            next.resume()
        } else {
            waiters.removeValue(forKey: key)
            lockedBottles.remove(key)
        }
    }
}

extension Wine {
    @MainActor
    static func acquireBottleLaunchLock(for bottleURL: URL) async {
        await BottleLaunchLockState.shared.acquire(for: bottleURL.standardizedFileURL)
    }

    @MainActor
    static func releaseBottleLaunchLock(for bottleURL: URL) {
        BottleLaunchLockState.shared.release(for: bottleURL.standardizedFileURL)
    }

    /// Serializes async launch-preparation work targeting the same bottle so
    /// concurrent launches cannot race on idle wineserver reconciliation,
    /// registry imports, or backend DLL staging.
    @MainActor
    static func withBottleLaunchLock<T>(
        bottleURL: URL,
        operation: @MainActor () async throws -> T
    ) async rethrows -> T {
        await acquireBottleLaunchLock(for: bottleURL)
        defer { releaseBottleLaunchLock(for: bottleURL) }
        return try await operation()
    }
}

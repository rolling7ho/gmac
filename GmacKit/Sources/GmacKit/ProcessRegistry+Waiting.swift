//
//  ProcessRegistry+Waiting.swift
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

extension ProcessRegistry {
    /// Waits until none of `pids` is alive, or `timeout` seconds elapse.
    ///
    /// Polling in short intervals keeps the common case fast: a process that
    /// honours SIGTERM is gone within a tick or two, so a quit does not block
    /// for the whole timeout.
    ///
    /// - Parameters:
    ///   - pids: The process IDs to watch.
    ///   - timeout: The maximum time to wait, in seconds.
    func waitUntilGone(_ pids: [Int32], timeout: TimeInterval) async {
        guard pids.contains(where: Self.isAlive) else { return }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000) // 100 ms
            if Task.isCancelled { return }
            if !pids.contains(where: Self.isAlive) { return }
        }
    }
}

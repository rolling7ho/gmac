//
//  WineIPv6Shim.swift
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

/// Resolves and injects Gmac's universal `libgmac-noipv6.dylib` interposition shim
/// into Wine process environments when host IPv6 connectivity is blackholed.
public enum WineIPv6Shim {
    /// File name of the compiled macOS interposition library.
    public static let libraryFileName = "libgmac-noipv6.dylib"
    /// Optional environment override pointing directly to `libgmac-noipv6.dylib`.
    public static let envOverrideKey = "GMAC_NOIPV6_SHIM_PATH"

    /// Returns the first existing `libgmac-noipv6.dylib` path across environment
    /// override, bundled application resources, executable directory, and a
    /// local repository build directory.
    public static func libraryURL(
        fileManager: FileManager = .default,
        processInfo: ProcessInfo = .processInfo,
        mainBundle: Bundle = .main
    ) -> URL? {
        if let overridePath = processInfo.environment[envOverrideKey], !overridePath.isEmpty {
            let overrideURL = URL(filePath: overridePath)
            if fileManager.fileExists(atPath: overrideURL.path(percentEncoded: false)) {
                return overrideURL
            }
        }

        if let resourceURL = mainBundle.resourceURL {
            let bundledURL = resourceURL.appending(path: libraryFileName)
            if fileManager.fileExists(atPath: bundledURL.path(percentEncoded: false)) {
                return bundledURL
            }
        }

        if let executableURL = mainBundle.executableURL {
            let siblingURL = executableURL.deletingLastPathComponent().appending(path: libraryFileName)
            if fileManager.fileExists(atPath: siblingURL.path(percentEncoded: false)) {
                return siblingURL
            }

            var cursor = executableURL.deletingLastPathComponent()
            while cursor.path != "/" {
                if cursor.lastPathComponent == ".build" {
                    let packageDir = cursor.deletingLastPathComponent()
                    let repoRoot = packageDir.lastPathComponent == "GmacKit"
                        ? packageDir.deletingLastPathComponent()
                        : packageDir
                    let devURL = repoRoot
                        .appending(path: "build")
                        .appending(path: "noipv6-shim")
                        .appending(path: libraryFileName)
                    if fileManager.fileExists(atPath: devURL.path(percentEncoded: false)) {
                        return devURL
                    }
                    break
                }
                cursor = cursor.deletingLastPathComponent()
            }
        }

        return nil
    }

    /// Injects `shimURL` into `environment["DYLD_INSERT_LIBRARIES"]`, preserving
    /// any existing colon-separated entries and avoiding duplicate insertion.
    public static func apply(
        to environment: inout [String: String],
        shimURL: URL? = libraryURL(),
        fileManager: FileManager = .default
    ) {
        guard let shimURL else {
            return
        }
        let shimPath = shimURL.path(percentEncoded: false)
        guard !shimPath.isEmpty, fileManager.fileExists(atPath: shimPath) else {
            return
        }

        let existing = (environment["DYLD_INSERT_LIBRARIES"] ?? "")
            .split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init)
        if existing.contains(shimPath) {
            return
        }

        let updated = existing + [shimPath]
        environment["DYLD_INSERT_LIBRARIES"] = updated.joined(separator: ":")
    }
}

//
//  URL+Extensions.swift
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

public extension String {
    /// Escapes shell metacharacters and removes control characters for safe shell interpolation.
    ///
    /// This property returns a string safe for use in shell commands by:
    /// 1. Removing control characters like newlines that could enable command injection through command chaining
    /// 2. Escaping shell metacharacters with backslashes
    ///
    /// - Important: Control characters are stripped rather than escaped because
    ///   backslash-escaped newlines in shell are treated as line continuations, which can enable command chaining
    ///   instead of representing literal newlines.
    var esc: String {
        let metacharacters: Set<Unicode.Scalar> = [
            "\\", "\"", "'", " ", "(", ")", "[", "]", "{", "}",
            "&", "|", ";", "<", ">", "`", "$", "!", "*", "?",
            "#", "~", "="
        ]
        var result = String.UnicodeScalarView()
        result.reserveCapacity(unicodeScalars.count)
        // Walk Unicode scalars rather than Characters so combining marks after
        // a shell metacharacter (e.g. ";\u{0301}") cannot bypass escaping.
        for scalar in unicodeScalars {
            if scalar.isASCII && (scalar.value < 32 || scalar.value == 127) {
                continue
            }
            if metacharacters.contains(scalar) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
    }
}

public extension URL {
    var esc: String {
        path.esc
    }

    func prettyPath() -> String {
        var prettyPath = path(percentEncoded: false)
        prettyPath = prettyPath
            .replacingOccurrences(of: Bundle.main.bundleIdentifier ?? Bundle.gmacBundleIdentifier, with: "Gmac")
        let userHome = "/Users/\(NSUserName())"
        if prettyPath == userHome {
            prettyPath = "~"
        } else if prettyPath.hasPrefix(userHome + "/") {
            prettyPath = "~" + prettyPath.dropFirst(userHome.count)
        }
        return prettyPath
    }

    /// NOT to be used for logic only as UI decoration
    func prettyPath(_ bottle: Bottle) -> String {
        var prettyPath = path(percentEncoded: false)
        prettyPath = prettyPath
            .replacingOccurrences(of: bottle.url.path(percentEncoded: false), with: "")
            .replacingOccurrences(of: "/drive_c/", with: "C:\\")
            .replacingOccurrences(of: "/", with: "\\")
        return prettyPath
    }

    /// There is probably a better way to do this
    func updateParentBottle(old: URL, new: URL) -> URL {
        let originalPath = path(percentEncoded: false)

        var oldBottlePath = old.path(percentEncoded: false)
        if oldBottlePath.last != "/" {
            oldBottlePath += "/"
        }

        var newBottlePath = new.path(percentEncoded: false)
        if newBottlePath.last != "/" {
            newBottlePath += "/"
        }

        let newPath = if originalPath.hasPrefix(oldBottlePath) {
            newBottlePath + originalPath.dropFirst(oldBottlePath.count)
        } else {
            originalPath
        }
        return URL(filePath: newPath)
    }
}

extension URL: @retroactive Identifiable {
    public var id: URL {
        self
    }
}

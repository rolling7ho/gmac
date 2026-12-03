//
//  BugPropertyDiagnosticsTests.swift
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

@Suite("Bug Regression Properties: Diagnostics and Security")
struct BugPropertyDiagnosticsTests {
    @Test("DiagnosticExporter escapes control characters and arbitrary strings into valid JSON")
    @MainActor
    func diagnosticExporterJSONControlCharacters() async {
        await checkPropertyAsync(
            PropertyConfig("DiagnosticExporter JSON escaping", seed: 0x4A53_4E01, iterations: 50),
            generate: { PropGen.controlCharString(lengthRange: 0 ... 24, using: &$0) },
            verify: { arguments in
                let tempDir = FileManager.default.temporaryDirectory
                    .appending(path: "prop-diag-json-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let bottle = Bottle(bottleUrl: tempDir)
                let program = Program(url: tempDir.appending(path: "game.exe"), bottle: bottle)
                program.settings.arguments = arguments

                let jsonString = DiagnosticExporter.programSettingsSummary(
                    program: program,
                    options: ExportOptions(includeSensitiveDetails: true)
                )
                let parsed = try JSONSerialization.jsonObject(with: Data(jsonString.utf8)) as? [String: String]
                try requireProperty(parsed?["arguments"] == arguments, "Decoded JSON arguments mismatched")
            }
        )
    }

    @Test("DiagnosticExporter.tailOfLogFile handles multi-byte UTF-8 sequences split across the 256 KiB boundary")
    func diagnosticExporterTailMultibyteBoundary() {
        checkProperty(
            PropertyConfig("DiagnosticExporter UTF-8 tail slicing", seed: 0x5441_4902, iterations: 16),
            generate: { generateLogTailCase(&$0) },
            verify: { sample in
                let tempDir = FileManager.default.temporaryDirectory
                    .appending(path: "prop-tail-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let logURL = tempDir.appending(path: "wine.log")
                try sample.payload.write(to: logURL)

                let tail = DiagnosticExporter.tailOfLogFile(logURL, lineCount: sample.trailingLines.count + 2)
                try requireProperty(!tail.contains("not UTF-8"), "Tail fell back to UTF-8 failure")
                for line in sample.trailingLines {
                    try requireProperty(tail.contains(line), "Missing trailing line '\(line)'")
                }
            }
        )
    }

    @Test("GmacWineSetupDiagnostics strips userinfo, query parameters, and fragments from URLs")
    func setupDiagnosticsSanitizesURLs() {
        checkProperty(
            PropertyConfig("Setup diagnostics URL sanitization", seed: 0x5552_4C03),
            generate: { generateCredentialURLCase(&$0) },
            verify: { sample in
                var diagnostics = GmacWineSetupDiagnostics()
                diagnostics.versionPlistURL = sample.fullURL

                let report = diagnostics.reportString(stage: "download")
                try requireProperty(!report.contains(sample.user), "Leaked URL user")
                try requireProperty(!report.contains(sample.password), "Leaked URL password")
                try requireProperty(!report.contains(sample.queryToken), "Leaked query token")
                try requireProperty(!report.contains(sample.fragment), "Leaked fragment")
                try requireProperty(report.contains(sample.sanitizedPrefix), "Missing sanitized URL")
            }
        )
    }

    @Test("Redactor removes sensitive keys case-insensitively and scrubs home directory paths")
    func redactorEnvironmentScrubbing() {
        checkProperty(
            PropertyConfig("Redactor environment filtering", seed: 0x5245_4404),
            generate: { generateEnvRedactionCase(&$0) },
            verify: { sample in
                let redacted = Redactor.redactEnvironment(sample.environment, includeSensitive: false)
                let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
                let normalizedHome = home.hasSuffix("/") ? String(home.dropLast()) : home

                for sensitiveKey in sample.sensitiveKeys {
                    try requireProperty(redacted[sensitiveKey] == nil, "Retained sensitive key \(sensitiveKey)")
                }
                for safeKey in sample.safeKeys {
                    let value = try #require(redacted[safeKey])
                    if !normalizedHome.isEmpty {
                        try requireProperty(!value.contains(normalizedHome), "Leaked home path in \(safeKey)")
                    }
                }
            }
        )
    }

    @Test("ShellQuoting round-trips arbitrary strings through /bin/sh without command substitution")
    func shellQuotingRoundTrip() {
        checkProperty(
            PropertyConfig("ShellQuoting /bin/sh round-trip", seed: 0x5348_5105, iterations: 1),
            generate: { generateShellQuotingBatch(count: 60, using: &$0) },
            verify: { inputs in
                let outputs = try evaluateQuotedBatchInSh(inputs)
                try requireProperty(outputs.count == inputs.count, "Output count mismatch: \(outputs.count)")
                for (expected, actual) in zip(inputs, outputs) {
                    try requireProperty(actual == expected, "Round-trip mismatch: '\(actual)' vs '\(expected)'")
                }
            }
        )
    }

    @Test("Program.writeTerminalScript enforces 0o700 permissions on temporary scripts")
    @MainActor
    func terminalScriptPermissions() async {
        await checkPropertyAsync(
            PropertyConfig("Program terminal script 0700 permissions", seed: 0x3730_3006, iterations: 20),
            generate: { generateArgList(&$0) },
            verify: { args in
                let tempDir = FileManager.default.temporaryDirectory
                    .appending(path: "prop-term-\(UUID().uuidString)")
                try FileManager.default.createDirectory(
                    at: tempDir.appending(path: "drive_c/windows/system32"),
                    withIntermediateDirectories: true
                )
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let bottle = Bottle(bottleUrl: tempDir)
                let program = Program(url: tempDir.appending(path: "game.exe"), bottle: bottle)
                let scriptURL = try await program.writeTerminalScript(
                    args: args,
                    overrideWriter: { _, _ in },
                    importer: { _, _ in },
                    bootstrapper: { _ in }
                )
                defer { try? FileManager.default.removeItem(at: scriptURL) }

                let attrs = try FileManager.default.attributesOfItem(atPath: scriptURL.path(percentEncoded: false))
                let perms = attrs[.posixPermissions] as? Int
                try requireProperty(perms == 0o700, "Expected 0o700 permissions, got \(String(describing: perms))")
            }
        )
    }
}

private struct LogTailSample {
    let payload: Data
    let trailingLines: [String]
}

private func generateLogTailCase(_ rng: inout SeededRNG) -> LogTailSample {
    let charChoice = PropGen.pick(from: ["é", "界", "🎮"], using: &rng)
    let multiBytes = Data(charChoice.utf8)
    let splitOffset = PropGen.int(in: 1 ... max(1, multiBytes.count - 1), using: &rng)

    let lineCount = PropGen.int(in: 1 ... 5, using: &rng)
    var trailingLines: [String] = []
    for idx in 0 ..< lineCount {
        trailingLines.append("tail-line-\(idx)-\(PropGen.asciiString(lengthRange: 4 ... 10, using: &rng))")
    }
    let suffix = Data((trailingLines.joined(separator: "\n") + "\n").utf8)
    let tailWindow = 256 * 1_024
    let fillerAfterChar = max(8, tailWindow - suffix.count - 1 - splitOffset)

    var payload = Data(repeating: 0x41, count: 64)
    payload.append(multiBytes)
    payload.append(0x0A)
    payload.append(Data(repeating: 0x42, count: fillerAfterChar))
    payload.append(0x0A)
    payload.append(suffix)
    return LogTailSample(payload: payload, trailingLines: trailingLines)
}

private struct CredentialURLSample {
    let user: String
    let password: String
    let queryToken: String
    let fragment: String
    let sanitizedPrefix: String
    let fullURL: String
}

private func generateCredentialURLCase(_ rng: inout SeededRNG) -> CredentialURLSample {
    let user = "usr" + PropGen.asciiString(lengthRange: 5 ... 8, using: &rng)
    let password = "pwd" + PropGen.asciiString(lengthRange: 6 ... 10, using: &rng)
    let token = "tok" + PropGen.asciiString(lengthRange: 6 ... 10, using: &rng)
    let fragment = "frag" + PropGen.asciiString(lengthRange: 5 ... 8, using: &rng)
    let host = PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 4 ... 8, using: &rng) + ".example"
    let path = "/v1/" + PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 4 ... 8, using: &rng)
    let prefix = "https://\(host)\(path)"
    let fullURL = "https://\(user):\(password)@\(host)\(path)?token=\(token)#\(fragment)"
    return CredentialURLSample(
        user: user,
        password: password,
        queryToken: token,
        fragment: fragment,
        sanitizedPrefix: prefix,
        fullURL: fullURL
    )
}

private struct EnvRedactionCase {
    let environment: [String: String]
    let sensitiveKeys: [String]
    let safeKeys: [String]
}

private func generateEnvRedactionCase(_ rng: inout SeededRNG) -> EnvRedactionCase {
    let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    let normalizedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
    var env: [String: String] = [:]
    var sensitiveKeys: [String] = []
    var safeKeys: [String] = []

    let sensCount = PropGen.int(in: 1 ... 4, using: &rng)
    for idx in 0 ..< sensCount {
        let pattern = PropGen.randomCase(PropGen.pick(from: Redactor.sensitiveKeyPatterns, using: &rng), using: &rng)
        let key = "APP_\(idx)_\(pattern)_VAR"
        env[key] = PropGen.asciiString(lengthRange: 4 ... 12, using: &rng)
        sensitiveKeys.append(key)
    }

    let safeCount = PropGen.int(in: 1 ... 4, using: &rng)
    for idx in 0 ..< safeCount {
        let key = "SAFE_VAR_\(idx)"
        let embedHome = PropGen.bool(&rng) ? "\(normalizedHome)/Games/\(idx)" : "plain_\(idx)"
        env[key] = embedHome
        safeKeys.append(key)
    }
    return EnvRedactionCase(environment: env, sensitiveKeys: sensitiveKeys, safeKeys: safeKeys)
}

private func generateShellQuotingBatch(count: Int, using rng: inout SeededRNG) -> [String] {
    let fragments = [
        "'", "\\", "'\u{0301}", "\\\u{0301}", "$(echo PWN)", "`id`", "$HOME", " ", "=", ";", "*", "?", "界"
    ]
    return (0 ..< count).map { _ in
        let pieces = PropGen.int(in: 1 ... 5, using: &rng)
        var text = ""
        for _ in 0 ..< pieces {
            text += PropGen.pick(from: fragments, using: &rng)
            text += PropGen.asciiString(lengthRange: 0 ... 4, using: &rng)
        }
        return text
    }
}

private func evaluateQuotedBatchInSh(_ inputs: [String]) throws -> [String] {
    let assignments = inputs.enumerated().map { idx, value in
        "v\(idx)=\(ShellQuoting.quoted(value))"
    }.joined(separator: "; ")
    let prints = inputs.indices.map { "\"$v\($0)\"" }.joined(separator: " ")
    let script = "\(assignments); printf '%s\\0' \(prints)"

    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", script]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try requireProperty(process.terminationStatus == 0, "/bin/sh exited with \(process.terminationStatus)")

    var fields: [String] = []
    var start = data.startIndex
    while start < data.endIndex {
        guard let nul = data[start...].firstIndex(of: 0) else { break }
        fields.append(String(bytes: data[start ..< nul], encoding: .utf8) ?? "")
        start = data.index(after: nul)
    }
    return fields
}

private func generateArgList(_ rng: inout SeededRNG) -> [String] {
    let count = PropGen.int(in: 0 ... 4, using: &rng)
    return (0 ..< count).map { _ in
        "--" + PropGen.asciiString(alphabet: PropGen.lowercaseAlpha, lengthRange: 2 ... 8, using: &rng)
    }
}

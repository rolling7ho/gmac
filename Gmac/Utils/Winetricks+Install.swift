//
//  Winetricks+Install.swift
//  Gmac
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
import GmacKit
import os

private let logger = Logger(subsystem: Bundle.gmacBundleIdentifier, category: "WinetricksInstall")

/// Progress events emitted during a headless winetricks verb installation.
enum WinetricksInstallProgress {
    /// The installation is being prepared (environment setup).
    case preparing
    /// A line of output from the winetricks process.
    case output(String)
    /// The installation completed with the given exit code.
    case completed(exitCode: Int32)
    /// The installation failed with an error message.
    case failed(String)
}

// MARK: - Headless Verb Installation

extension Winetricks {
    /// Installs a single winetricks verb headlessly via Process.
    ///
    /// Runs the verb installation as a child process (not via Terminal AppleScript),
    /// streaming stdout and stderr lines as ``WinetricksInstallProgress/output(_:)``
    /// events. This keeps volume access attributed to Gmac rather than Terminal.
    ///
    /// After successful completion, the ``WinetricksVerbCache`` is refreshed
    /// by calling ``loadInstalledVerbs(for:)``.
    ///
    /// - Parameters:
    ///   - verb: The winetricks verb name to install (e.g. "vcrun2019").
    ///   - bottle: The bottle whose prefix to install into.
    ///   - timeout: Maximum time in seconds before the process is terminated.
    ///     Defaults to 600 seconds (10 minutes).
    /// - Returns: An ``AsyncStream`` of progress events.
    static func installVerb(
        _ verb: String,
        for bottle: Bottle,
        timeout: TimeInterval = 600
    ) -> AsyncStream<WinetricksInstallProgress> {
        AsyncStream { continuation in
            let task = Task {
                await executeVerbInstall(verb, for: bottle, timeout: timeout, continuation: continuation)
            }
            // A consumer that stops iterating (the install sheet's Cancel)
            // cancels the install rather than leaving it running headless.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Installs multiple winetricks verbs sequentially with per-verb progress.
    ///
    /// Verbs are installed one at a time in the order given. A failure in
    /// one verb does not prevent subsequent verbs from being attempted.
    ///
    /// - Parameters:
    ///   - verbs: The winetricks verb names to install.
    ///   - bottle: The bottle whose prefix to install into.
    /// - Returns: An ``AsyncStream`` of tuples pairing the current verb
    ///   name with its progress event.
    static func installVerbs(
        _ verbs: [String],
        for bottle: Bottle
    ) -> AsyncStream<(verb: String, progress: WinetricksInstallProgress)> {
        AsyncStream { continuation in
            let task = Task {
                for verb in verbs where !Task.isCancelled {
                    for await progress in installVerb(verb, for: bottle) {
                        continuation.yield((verb: verb, progress: progress))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Private Helpers

    /// Configures and returns a Process for running a winetricks verb.
    ///
    /// The vcrun verbs are passed `--force`: Microsoft rotates the vc_redist
    /// binaries in place, so the checksums pinned in the bundled winetricks go
    /// stale between releases and the unattended install aborts with exit 1 on
    /// the SHA256 mismatch (winetricks#2195).
    ///
    /// They also get `-q` (W_OPT_UNATTENDED, adds `/q` to the redist install):
    /// without it the vc_redist installer shows its wizard and waits for a
    /// click nothing in the panel prompts for, so the process never exits and
    /// the winetricks.log entry is never written. Scoped to the vcrun verbs
    /// until other verbs are checked for unattended behavior.
    private static func configureInstallProcess(
        verb: String,
        bottleURL: URL,
        syncEnvironment: [String: String],
        resourcesURL: URL
    ) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        let winetricksPath = resourcesURL.appending(path: "winetricks").path(percentEncoded: false)
        var arguments = ["bash", winetricksPath]
        if verb.hasPrefix("vcrun") {
            arguments.append("--force")
            arguments.append("-q")
        }
        arguments.append(verb)
        process.arguments = arguments
        var environment: [String: String] = [
            "WINEPREFIX": bottleURL.path(percentEncoded: false),
            "WINE": "wine64",
            "PATH": [
                GmacWineInstaller.binFolder.path(percentEncoded: false),
                resourcesURL.path(percentEncoded: false),
                "/usr/bin",
                "/bin"
            ].joined(separator: ":"),
            "HOME": NSHomeDirectory()
        ]
        for key in Wine.syncEnvironmentKeys {
            environment.removeValue(forKey: key)
        }
        environment.merge(syncEnvironment) { _, new in new }
        process.environment = environment
        return process
    }

    /// Attaches readability handlers that forward pipe output as progress events.
    private static func attachOutputHandlers(
        stdout: Pipe,
        stderr: Pipe,
        continuation: AsyncStream<WinetricksInstallProgress>.Continuation
    ) {
        let handler: @Sendable (FileHandle) -> Void = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                // Remove the handler on EOF so the file handle does not keep firing in a busy loop.
                handle.readabilityHandler = nil
                return
            }
            guard let line = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !line.isEmpty
            else { return }
            continuation.yield(.output(line))
        }
        stdout.fileHandleForReading.readabilityHandler = handler
        stderr.fileHandleForReading.readabilityHandler = handler
    }

    /// Executes the verb installation process with timeout and cache refresh.
    private static func executeVerbInstall(
        _ verb: String,
        for bottle: Bottle,
        timeout: TimeInterval,
        continuation: AsyncStream<WinetricksInstallProgress>.Continuation
    ) async {
        continuation.yield(.preparing)

        let (bottleURL, syncEnv) = await MainActor.run {
            (bottle.url, Wine.syncEnvironment(for: bottle))
        }
        guard let resourcesURL = locateResourcesURL() else {
            logger.warning("Could not locate cabextract resource for winetricks install")
            continuation.yield(.failed("Missing cabextract resource"))
            continuation.finish()
            return
        }

        let process = configureInstallProcess(
            verb: verb,
            bottleURL: bottleURL,
            syncEnvironment: syncEnv,
            resourcesURL: resourcesURL
        )
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        attachOutputHandlers(stdout: stdoutPipe, stderr: stderrPipe, continuation: continuation)

        guard !Task.isCancelled else {
            clearHandlers(stdout: stdoutPipe, stderr: stderrPipe)
            continuation.finish()
            return
        }

        do {
            try await withTaskCancellationHandler {
                try await runAndWaitForCompletion(process, verb: verb, timeout: timeout)
            } onCancel: {
                if process.isRunning {
                    logger.info("winetricks install '\(verb)' cancelled, terminating")
                    process.terminate()
                }
            }
        } catch {
            clearHandlers(stdout: stdoutPipe, stderr: stderrPipe)
            logger.error("Failed to launch winetricks install: \(error.localizedDescription)")
            continuation.yield(.failed(error.localizedDescription))
            continuation.finish()
            return
        }

        clearHandlers(stdout: stdoutPipe, stderr: stderrPipe)

        let exitCode = process.terminationStatus
        logger.info("winetricks install '\(verb)' exited with status \(exitCode)")
        continuation.yield(.completed(exitCode: exitCode))

        // Refresh the verb cache after installation
        _ = await Winetricks.loadInstalledVerbs(for: bottle)
        continuation.finish()
    }

    private static func locateResourcesURL() -> URL? {
        Bundle.main.url(forResource: "cabextract", withExtension: nil)?.deletingLastPathComponent()
    }

    private static func clearHandlers(stdout: Pipe, stderr: Pipe) {
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
    }

    /// Launches the process and suspends without blocking a cooperative thread until exit or timeout.
    private static func runAndWaitForCompletion(
        _ process: Process,
        verb: String,
        timeout: TimeInterval
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let timeoutTask = Task {
                try await Task.sleep(for: .seconds(timeout))
                if process.isRunning {
                    logger.warning("winetricks install '\(verb)' timed out after \(Int(timeout)) seconds")
                    process.terminate()
                }
            }
            process.terminationHandler = { _ in
                timeoutTask.cancel()
                continuation.resume()
            }
            do {
                try process.run()
                logger.info("Started winetricks install for verb '\(verb)'")
            } catch {
                timeoutTask.cancel()
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

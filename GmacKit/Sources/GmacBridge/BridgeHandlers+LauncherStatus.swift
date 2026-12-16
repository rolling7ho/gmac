//
//  BridgeHandlers+LauncherStatus.swift
//  GmacBridge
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
import CoreGraphics
import Foundation
import GmacKit

extension BridgeRouter {
    @MainActor
    func launcherStatus(params: [String: JSONValue]) async -> JSONValue {
        let bottlePath = params["bottlePath"]?.stringValue
        let programName = params["programName"]?.stringValue
        let steamAppID = params["steamAppId"]?.intValue
        let canonicalBottle = bottlePath.flatMap {
            $0.isEmpty ? nil : Self.canonicalBottlePath(URL(filePath: $0))
        }
        let bottleURL = canonicalBottle.map { URL(filePath: $0) }

        let hostProcesses = await SteamLauncher.hostSteamProcessIDs()
        let steamPIDs = hostProcesses.steam
        let webHelperPIDs = hostProcesses.webHelper
        let steamWindowPIDs = visibleWindowOwnerPIDs(matching: steamPIDs.union(webHelperPIDs))
        let steamUiReady = !webHelperPIDs.isEmpty && !steamWindowPIDs.isEmpty
        let wineserverRunning = bottleURL.map {
            HostProcessInspector.hasRunningWineserver(inBottleAt: $0) == true
        } ?? HostProcessInspector.hasRunningWineserver()
        let activeWineProcesses = HostProcessInspector.runningWineExeCount(inBottleAt: bottleURL)
        let (programRunning, chainedLauncherRunning) = resolveProgramStatus(
            programName: programName, steamAppID: steamAppID, bottleURL: bottleURL
        )

        let tracker = SteamLaunchTracker.shared
        let wasLaunching = if let canonicalBottle {
            tracker.isLaunching(bottlePath: canonicalBottle)
        } else {
            tracker.isAnyLaunching()
        }

        if steamUiReady, wasLaunching {
            if let canonicalBottle {
                tracker.clearLaunching(bottlePath: canonicalBottle)
            } else {
                tracker.clearAllLaunching()
            }
            activateRunningSteamWindows(steamPIDs: steamPIDs, webHelperPIDs: webHelperPIDs)
        }

        let isLaunching = if let canonicalBottle {
            tracker.isLaunching(bottlePath: canonicalBottle)
        } else {
            tracker.isAnyLaunching()
        }

        return .object([
            "steamRunning": .bool(!steamPIDs.isEmpty),
            "steamUiReady": .bool(steamUiReady),
            "steamLaunching": .bool(isLaunching),
            "wineserverRunning": .bool(wineserverRunning),
            "activeWineProcesses": .int(activeWineProcesses),
            "programRunning": programRunning.map { .bool($0) } ?? .null,
            "chainedLauncherRunning": .bool(chainedLauncherRunning)
        ])
    }

    @MainActor
    private func resolveProgramStatus(
        programName: String?,
        steamAppID: Int?,
        bottleURL: URL?
    ) -> (programRunning: Bool?, chainedLauncherRunning: Bool) {
        if let programName, !programName.isEmpty {
            let running = HostProcessInspector.isProcessRunning(
                imageName: programName, inBottleAt: bottleURL
            ) ?? false
            return (running, false)
        }
        guard let steamAppID, let bottleURL else {
            return (nil, false)
        }
        let runningLower = Set(
            HostProcessInspector.runningUserWineExeNames(inBottleAt: bottleURL)
                .map { $0.lowercased() }
        )
        let plan = LaunchResolver.plan(steamAppId: steamAppID)
        var targetExes = Set(plan.gameExecutables.map { $0.lowercased() })
        if targetExes.isEmpty,
           let installURL = SteamLibrary.enumerate(bottleURL: bottleURL)
               .first(where: { $0.appId == steamAppID })?.installURL {
            targetExes = SteamLibrary.executableNames(under: installURL)
        }
        let programRunning = targetExes.isEmpty ? nil : !runningLower.isDisjoint(with: targetExes)
        let chainedExes = Set(
            plan.startsLaunchers.flatMap {
                $0.chainExecutables + $0.gracefulExitExecutables + $0.backgroundServiceExecutables
            }.map { $0.lowercased() }
        )
        return (programRunning, !runningLower.isDisjoint(with: chainedExes))
    }

    func visibleWindowOwnerPIDs(matching targetPIDs: Set<pid_t>) -> [pid_t] {
        Self.visibleWindowOwnerPIDs(matching: targetPIDs)
    }

    nonisolated static func visibleWindowOwnerPIDs(matching targetPIDs: Set<pid_t>) -> [pid_t] {
        guard !targetPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]]
        else {
            return []
        }

        var maxAreaByPID: [pid_t: Double] = [:]
        for window in list {
            guard (window[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  let pidValue = window[kCGWindowOwnerPID as String] as? NSNumber,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 200,
                  height >= 100
            else {
                continue
            }
            let pid = pid_t(pidValue.int32Value)
            guard targetPIDs.contains(pid) else { continue }
            let area = width * height
            maxAreaByPID[pid] = max(maxAreaByPID[pid] ?? 0, area)
        }

        return maxAreaByPID
            .sorted { $0.value > $1.value }
            .map(\.key)
    }

    @MainActor
    func activateRunningSteamWindows(steamPIDs: Set<Int32>, webHelperPIDs: Set<Int32>) {
        let knownPIDs = steamPIDs.union(webHelperPIDs)
        let visiblePIDs = visibleWindowOwnerPIDs(matching: knownPIDs)
        if !visiblePIDs.isEmpty {
            for pid in visiblePIDs {
                if let app = NSRunningApplication(processIdentifier: pid) {
                    app.activate(options: [.activateAllWindows])
                }
            }
            return
        }

        let wineRoot = GmacWineInstaller.libraryFolder.path(percentEncoded: false)
        var candidates: [NSRunningApplication] = []
        for pid in knownPIDs {
            if let app = NSRunningApplication(processIdentifier: pid) {
                candidates.append(app)
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let path = app.executableURL?.path(percentEncoded: false), path.hasPrefix(wineRoot) {
                candidates.append(app)
            }
        }

        var seen = Set<pid_t>()
        for app in candidates where seen.insert(app.processIdentifier).inserted {
            if app.activationPolicy == .regular {
                app.activate(options: [.activateAllWindows])
            }
        }
    }
}

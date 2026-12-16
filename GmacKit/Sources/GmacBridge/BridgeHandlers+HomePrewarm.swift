//
//  BridgeHandlers+HomePrewarm.swift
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

import Foundation
import GmacKit

extension BridgeRouter {
    @MainActor
    func prewarmBottle(params: [String: JSONValue]) async -> JSONValue {
        var bottlesList = BottleData()
        let bottles = bottlesList.loadBottles().filter(\.isAvailable)
        let targetBottle: Bottle? = if let rawPath = params["bottlePath"]?.stringValue, !rawPath.isEmpty {
            bottles.first { Self.canonicalBottlePath($0.url) == Self.canonicalBottlePath(URL(filePath: rawPath)) }
        } else {
            SteamInstaller.steamBottle(in: bottles) ?? bottles.first
        }
        guard let bottle = targetBottle else {
            if HostIPv6Probe.cachedIsIPv6Blackholed() == nil {
                Task.detached(priority: .utility) {
                    _ = await HostIPv6Probe.isIPv6BlackholedAsync()
                }
            }
            return .object(["prewarmed": .bool(false), "reason": .string("no_bottle")])
        }

        let canonical = Self.canonicalBottlePath(bottle.url)
        let tracker = SteamLaunchTracker.shared
        guard !tracker.isLaunching(bottlePath: canonical),
              !tracker.isPrewarming(bottlePath: canonical),
              HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url) != true
        else {
            if HostIPv6Probe.cachedIsIPv6Blackholed() == nil {
                Task.detached(priority: .utility) {
                    _ = await HostIPv6Probe.isIPv6BlackholedAsync()
                }
            }
            return .object(["prewarmed": .bool(false), "reason": .string("already_active")])
        }

        let bottleURL = bottle.url
        let disableIPv6 = await HostIPv6Probe.isIPv6BlackholedAsync()
        let prewarmEnv = Wine.prewarmEnvironment(for: bottle, disableIPv6: disableIPv6)
        Wine.recordWineserverIPv6State(for: bottleURL, disabled: disableIPv6)
        let task = Task.detached(priority: .utility) {
            Wine.prewarmPrefix(at: bottleURL, environment: prewarmEnv)
        }
        tracker.beginPrewarm(bottlePath: canonical, task: task)
        let succeeded = await task.value
        if !succeeded,
           HostProcessInspector.hasRunningWineserver(inBottleAt: bottleURL, maxAge: 0) != true {
            Wine.clearWineserverIPv6State(for: bottleURL)
        }
        let userExes = HostProcessInspector.runningUserWineExeCount(inBottleAt: bottleURL, maxAge: 0)
        tracker.endPrewarm(
            bottlePath: canonical,
            markPrewarmed: succeeded && userExes == 0 && !tracker.isLaunching(bottlePath: canonical)
        )
        return .object([
            "prewarmed": .bool(succeeded),
            "bottlePath": .string(canonical)
        ])
    }

    @discardableResult
    @MainActor
    func cleanupPrewarmedBottles() async -> JSONValue {
        let tracker = SteamLaunchTracker.shared
        await tracker.awaitActivePrewarms()
        let candidatePaths = tracker.takeAllPrewarmedPaths()
        guard !candidatePaths.isEmpty else {
            return .object(["stoppedCount": .int(0)])
        }

        var bottlesList = BottleData()
        let bottles = bottlesList.loadBottles()
        let byPath = Dictionary(
            bottles.map { (Self.canonicalBottlePath($0.url), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var stoppedCount = 0
        for path in candidatePaths {
            guard let bottle = byPath[path],
                  HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url, maxAge: 0) == true,
                  HostProcessInspector.runningUserWineExeCount(
                      inBottleAt: bottle.url,
                      maxAge: HostProcessInspector.defaultTTL
                  ) == 0,
                  !tracker.isLaunching(bottlePath: path)
            else {
                continue
            }
            Wine.killBottleAndWait(bottle: bottle, timeout: 3)
            stoppedCount += 1
        }
        return .object(["stoppedCount": .int(stoppedCount)])
    }

    @MainActor
    func stopPrewarmedBottleIfIdle(_ bottle: Bottle) async {
        let canonical = Self.canonicalBottlePath(bottle.url)
        let tracker = SteamLaunchTracker.shared
        await tracker.awaitActivePrewarm(forBottlePath: canonical)
        guard tracker.isPrewarmed(bottlePath: canonical) else {
            return
        }
        tracker.clearPrewarmed(bottlePath: canonical)
        guard HostProcessInspector.hasRunningWineserver(inBottleAt: bottle.url, maxAge: 0) == true,
              HostProcessInspector.runningUserWineExeCount(
                  inBottleAt: bottle.url,
                  maxAge: HostProcessInspector.defaultTTL
              ) == 0,
              !tracker.isLaunching(bottlePath: canonical)
        else {
            return
        }
        Wine.killBottleAndWait(bottle: bottle, timeout: 3)
    }
}

@MainActor
final class SteamLaunchTracker {
    enum SerializedLaunchOutcome<T> {
        case completed(T)
        case coalesced
    }

    static let shared = SteamLaunchTracker()

    private var launchingUntil: [String: Date] = [:]
    private var prewarmTasks: [String: Task<Bool, Never>] = [:]
    private var prewarmedBottles: Set<String> = []
    private var activeLaunchKeys: [String: String] = [:]
    private var lockedLaunchBottles: Set<String> = []
    private var launchWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    private init() {}

    func activeLaunchKey(forBottlePath bottlePath: String) -> String? {
        activeLaunchKeys[bottlePath]
    }

    func runSerializedLaunch<T>(
        bottlePath: String,
        key: String,
        operation: @MainActor () async throws -> T
    ) async throws -> SerializedLaunchOutcome<T> {
        if activeLaunchKeys[bottlePath] == key {
            return .coalesced
        }

        if lockedLaunchBottles.contains(bottlePath) {
            await withCheckedContinuation { continuation in
                launchWaiters[bottlePath, default: []].append(continuation)
            }
            if activeLaunchKeys[bottlePath] == key {
                releaseLaunchLock(for: bottlePath)
                return .coalesced
            }
        } else {
            lockedLaunchBottles.insert(bottlePath)
        }

        activeLaunchKeys[bottlePath] = key
        defer {
            if activeLaunchKeys[bottlePath] == key {
                activeLaunchKeys.removeValue(forKey: bottlePath)
            }
            releaseLaunchLock(for: bottlePath)
        }

        return .completed(try await operation())
    }

    private func releaseLaunchLock(for bottlePath: String) {
        if var queue = launchWaiters[bottlePath], !queue.isEmpty {
            let next = queue.removeFirst()
            launchWaiters[bottlePath] = queue.isEmpty ? nil : queue
            next.resume()
        } else {
            launchWaiters.removeValue(forKey: bottlePath)
            lockedLaunchBottles.remove(bottlePath)
        }
    }

    func isPrewarming(bottlePath: String) -> Bool {
        prewarmTasks[bottlePath] != nil
    }

    func isPrewarmed(bottlePath: String) -> Bool {
        prewarmedBottles.contains(bottlePath)
    }

    func beginPrewarm(bottlePath: String, task: Task<Bool, Never>) {
        prewarmTasks[bottlePath] = task
    }

    func endPrewarm(bottlePath: String, markPrewarmed: Bool) {
        prewarmTasks.removeValue(forKey: bottlePath)
        if markPrewarmed {
            prewarmedBottles.insert(bottlePath)
        } else {
            prewarmedBottles.remove(bottlePath)
        }
    }

    func clearPrewarmed(bottlePath: String) {
        prewarmedBottles.remove(bottlePath)
    }

    func awaitActivePrewarms() async {
        let tasks = Array(prewarmTasks.values)
        for task in tasks {
            _ = await task.value
        }
    }

    func awaitActivePrewarm(forBottlePath bottlePath: String) async {
        if let task = prewarmTasks[bottlePath] {
            _ = await task.value
        }
    }

    func takeAllPrewarmedPaths() -> [String] {
        let paths = Array(prewarmedBottles)
        prewarmedBottles.removeAll()
        return paths
    }

    func markLaunching(bottlePath: String, duration: TimeInterval = 90) {
        launchingUntil[bottlePath] = Date.now.addingTimeInterval(duration)
    }

    func clearLaunching(bottlePath: String) {
        launchingUntil.removeValue(forKey: bottlePath)
    }

    func clearAllLaunching() {
        launchingUntil.removeAll()
    }

    func isLaunching(bottlePath: String) -> Bool {
        pruneExpired()
        return launchingUntil[bottlePath] != nil
    }

    func isAnyLaunching() -> Bool {
        pruneExpired()
        return !launchingUntil.isEmpty
    }

    private func pruneExpired() {
        let now = Date.now
        launchingUntil = launchingUntil.filter { $0.value > now }
    }
}

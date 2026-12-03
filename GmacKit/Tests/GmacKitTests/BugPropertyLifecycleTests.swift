//
//  BugPropertyLifecycleTests.swift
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

@Suite("Bug Regression Properties: Lifecycle and Cancellation")
struct BugPropertyLifecycleTests {
    @Test("BottleOperations.remove clears inFlight and preserves registry when deletion fails")
    @MainActor
    func bottleRemoveFailureClearsInFlight() async {
        await checkPropertyAsync(
            PropertyConfig("BottleOperations.remove failure recovery", seed: 0x4252_4D01, iterations: 25),
            generate: { generateBottleRemoveCase(&$0) },
            verify: { try verifyBottleRemoveFailure($0) }
        )
    }

    @Test("TroubleshootingFlowEngine cancels stale in-flight checks on navigation or reset")
    @MainActor
    func flowEngineCancelsStaleCheck() async {
        await checkPropertyAsync(
            PropertyConfig("TroubleshootingFlowEngine stale check cancellation", seed: 0x464C_5702, iterations: 12),
            generate: { generateFlowCancelCase(&$0) },
            verify: { try await verifyFlowCheckCancellation($0) }
        )
    }

    @Test("AudioTroubleshootingEngine cancels stale probes on reset")
    @MainActor
    func audioEngineCancelsStaleProbes() async {
        await checkPropertyAsync(
            PropertyConfig("AudioTroubleshootingEngine stale probe cancellation", seed: 0x4155_4403, iterations: 10),
            generate: { generateAudioCancelCase(&$0) },
            verify: { try await verifyAudioProbeCancellation($0) }
        )
    }

    @Test("SteamClientOrchestrator.stop suppresses launchError on cancellation")
    @MainActor
    func orchestratorStopSuppressesLaunchError() async {
        await checkPropertyAsync(
            PropertyConfig("SteamClientOrchestrator.stop cancellation", seed: 0x4F52_4304, iterations: 8),
            generate: { PropGen.int(in: 0 ... 1, using: &$0) },
            verify: { try await verifyOrchestratorCancellation(gameIndex: $0) }
        )
    }
}

private struct BottleRemoveCase {
    let count: Int
    let targetIndex: Int
}

private func generateBottleRemoveCase(_ rng: inout SeededRNG) -> BottleRemoveCase {
    let count = PropGen.int(in: 1 ... 6, using: &rng)
    let targetIndex = PropGen.int(in: 0 ... (count - 1), using: &rng)
    return BottleRemoveCase(count: count, targetIndex: targetIndex)
}

@MainActor
private func verifyBottleRemoveFailure(_ sample: BottleRemoveCase) throws {
    let tempDir = FileManager.default.temporaryDirectory.appending(path: "prop-rm-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    final class TestRegistry: BottleRegistry {
        var bottles: [Bottle] = []
        var bottlePaths: [URL] = []

        func bottle(for url: URL) -> Bottle? {
            bottles.first { $0.url == url }
        }

        func loadBottles() {}
    }

    let registry = TestRegistry()
    for idx in 0 ..< sample.count {
        let bottleURL = tempDir.appending(path: "Bottle_\(idx)")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        registry.bottles.append(Bottle(bottleUrl: bottleURL))
        registry.bottlePaths.append(bottleURL)
    }

    let expectedPaths = registry.bottlePaths
    let target = registry.bottles[sample.targetIndex]
    try FileManager.default.removeItem(at: target.url)

    BottleOperations.remove(bottleAt: target.url, deleteFiles: true, registry: registry)
    try requireProperty(!target.inFlight, "Bottle remained inFlight after failed deletion")
    try requireProperty(registry.bottlePaths == expectedPaths, "Registry paths mutated on failed deletion")
}

private enum FlowCancelAction: CaseIterable {
    case startOver
    case goBack
    case escalate
    case navigateOther
}

private struct FlowCancelCase {
    let action: FlowCancelAction
    let delayMs: Int
}

private func generateFlowCancelCase(_ rng: inout SeededRNG) -> FlowCancelCase {
    FlowCancelCase(
        action: PropGen.pick(from: FlowCancelAction.allCases, using: &rng),
        delayMs: PropGen.int(in: 20 ... 45, using: &rng)
    )
}

private func makeCancellationFlow() -> FlowDefinition {
    FlowDefinition(
        version: 1,
        categoryId: "graphics",
        nodes: [
            "entry": FlowStepNode(id: "entry", type: .info, phase: .checks, title: "Entry"),
            "start": FlowStepNode(
                id: "start",
                type: .check,
                phase: .checks,
                checkId: "delayed.check",
                on: ["pass": "after"]
            ),
            "other": FlowStepNode(id: "other", type: .info, phase: .checks, title: "Other"),
            "after": FlowStepNode(id: "after", type: .info, phase: .checks, title: "After")
        ],
        entryNodeId: "entry"
    )
}

@MainActor
private func verifyFlowCheckCancellation(_ sample: FlowCancelCase) async throws {
    struct DelayedCheck: TroubleshootingCheck {
        let checkId = "delayed.check"
        let delayMs: Int

        func run(params: [String: String], context: CheckContext) async -> CheckResult {
            try? await Task.sleep(for: .milliseconds(delayMs))
            return CheckResult(outcome: .pass, summary: "Done")
        }
    }

    final class NullStore: TroubleshootingSessionStoring {
        func save(_ session: TroubleshootingSession) {}
        func completeSession(_ session: TroubleshootingSession) {}
    }

    let registry = CheckRegistry()
    registry.register(DelayedCheck(delayMs: sample.delayMs))
    let engine = TroubleshootingFlowEngine(
        flowDefinitions: ["graphics": makeCancellationFlow()],
        fragments: [:],
        checkRegistry: registry,
        sessionStore: NullStore()
    )

    engine.selectCategory(.graphics)
    engine.navigateToNode("start")
    try requireProperty(engine.isRunningCheck, "Expected active check before cancellation")

    switch sample.action {
    case .startOver:
        engine.startOver()
    case .goBack:
        engine.goBack()
    case .escalate:
        engine.escalate()
    case .navigateOther:
        engine.navigateToNode("other")
    }

    try await Task.sleep(for: .milliseconds(sample.delayMs + 40))
    try requireProperty(!engine.isRunningCheck, "isRunningCheck stayed true after stale check")
    try requireProperty(engine.currentNode?.id != "after", "Stale check navigated to 'after'")
    try requireProperty(engine.session.checkResults.isEmpty, "Stale check recorded checkResults")
}

private struct AudioCancelCase {
    let symptom: AudioSymptom
    let probeCount: Int
    let delayMs: Int
}

private func generateAudioCancelCase(_ rng: inout SeededRNG) -> AudioCancelCase {
    AudioCancelCase(
        symptom: PropGen.pick(from: AudioSymptom.allCases, using: &rng),
        probeCount: PropGen.int(in: 1 ... 3, using: &rng),
        delayMs: PropGen.int(in: 20 ... 40, using: &rng)
    )
}

@MainActor
private func verifyAudioProbeCancellation(_ sample: AudioCancelCase) async throws {
    struct DelayedProbe: AudioProbe {
        let id: String
        let displayName: String
        let delayMs: Int

        func run() async -> AudioProbeResult {
            try? await Task.sleep(for: .milliseconds(delayMs))
            return AudioProbeResult(probeId: id, status: .passed, summary: "OK")
        }
    }

    let probes = (0 ..< sample.probeCount).map { idx in
        DelayedProbe(id: "delayed_\(idx)", displayName: "Probe \(idx)", delayMs: sample.delayMs)
    }
    let engine = AudioTroubleshootingEngine(probes: probes)
    engine.selectSymptom(sample.symptom)
    try requireProperty(engine.wizardState == .runningProbes, "Expected .runningProbes")

    engine.reset()
    try requireProperty(engine.wizardState == .pickSymptom, "Expected .pickSymptom immediately after reset")

    try await Task.sleep(for: .milliseconds(sample.delayMs * sample.probeCount + 40))
    try requireProperty(engine.wizardState == .pickSymptom, "Stale probe altered wizardState")
    try requireProperty(engine.probeResults.isEmpty, "Stale probe populated probeResults")
}

@MainActor
private func verifyOrchestratorCancellation(gameIndex: Int) async throws {
    let (bottle, games) = try SteamOrchestratorFixture.makeBottle()
    let driver = FakeSteamClientDriver(script: [[]])
    var timing = SteamOrchestratorFixture.patient
    timing.clientReadyTimeout = 60
    let orchestrator = SteamClientOrchestrator(bottle: bottle, driver: driver, timing: timing)

    let targetGame = games[gameIndex % games.count]
    orchestrator.launch(targetGame)
    try await Task.sleep(for: .milliseconds(15))
    orchestrator.stop()

    await SteamOrchestratorFixture.eventually("cancelled launch clears phase") {
        orchestrator.phases.isEmpty
    }
    try requireProperty(
        orchestrator.launchError == nil,
        "Stopped launch recorded error: \(orchestrator.launchError ?? "")"
    )
}

//
//  PropertyTestSupport.swift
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
import Testing

/// Deterministic SplitMix64 generator for reproducible property tests.
struct SeededRNG: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

/// Configuration for a single property test run, supporting optional environment overrides.
struct PropertyConfig: Sendable {
    let name: String
    let seed: UInt64
    let iterations: Int
    let maxShrinkSteps: Int

    init(
        _ name: String,
        seed: UInt64,
        iterations: Int = 100,
        maxShrinkSteps: Int = 40
    ) {
        let env = ProcessInfo.processInfo.environment
        self.name = name
        if let seedText = env["GMAC_PROP_SEED"], let parsedSeed = UInt64(seedText) {
            self.seed = parsedSeed
        } else {
            self.seed = seed
        }
        if let iterText = env["GMAC_PROP_ITERATIONS"], let parsedIter = Int(iterText), parsedIter > 0 {
            self.iterations = parsedIter
        } else {
            self.iterations = iterations
        }
        self.maxShrinkSteps = maxShrinkSteps
    }
}

/// Error raised when a property invariant check fails.
struct PropertyViolation: Error, CustomStringConvertible {
    let description: String

    init(_ message: String) {
        self.description = message
    }
}

/// Throws `PropertyViolation` when `condition` is false.
func requireProperty(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition {
        throw PropertyViolation(message())
    }
}

/// Runs a synchronous property check across seeded iterations and shrinks the first counterexample.
func checkProperty<Input>(
    _ config: PropertyConfig,
    generate: (inout SeededRNG) -> Input,
    shrink: ((Input) -> [Input])? = nil,
    verify: (Input) throws -> Void
) {
    var rng = SeededRNG(seed: config.seed)
    for iteration in 0 ..< config.iterations {
        let candidate = generate(&rng)
        do {
            try verify(candidate)
        } catch {
            let shrunk = shrinkCounterexample(
                initial: candidate,
                maxSteps: config.maxShrinkSteps,
                shrink: shrink,
                verify: verify
            )
            Issue.record(
                """
                Property '\(config.name)' failed at iteration \(iteration) \
                (seed=\(config.seed)): \(shrunk.error). \
                Counterexample: \(String(describing: shrunk.input))
                """
            )
            return
        }
    }
}

/// Runs an asynchronous property check on the main actor across seeded iterations.
@MainActor
func checkPropertyAsync<Input>(
    _ config: PropertyConfig,
    generate: (inout SeededRNG) -> Input,
    verify: (Input) async throws -> Void
) async {
    var rng = SeededRNG(seed: config.seed)
    for iteration in 0 ..< config.iterations {
        let candidate = generate(&rng)
        do {
            try await verify(candidate)
        } catch {
            Issue.record(
                """
                Property '\(config.name)' failed at iteration \(iteration) \
                (seed=\(config.seed)): \(error). \
                Counterexample: \(String(describing: candidate))
                """
            )
            return
        }
    }
}

private func shrinkCounterexample<Input>(
    initial: Input,
    maxSteps: Int,
    shrink: ((Input) -> [Input])?,
    verify: (Input) throws -> Void
) -> (input: Input, error: any Error) {
    var bestInput = initial
    var bestError: any Error = PropertyViolation("unknown failure")
    do {
        try verify(initial)
    } catch {
        bestError = error
    }
    guard let shrink else {
        return (bestInput, bestError)
    }
    for _ in 0 ..< maxSteps {
        var foundSmaller = false
        for candidate in shrink(bestInput) {
            do {
                try verify(candidate)
            } catch {
                bestInput = candidate
                bestError = error
                foundSmaller = true
                break
            }
        }
        if !foundSmaller {
            break
        }
    }
    return (bestInput, bestError)
}

/// Deterministic generators and shrinkers built on `SeededRNG`.
enum PropGen {
    static let lowercaseAlpha = Array("abcdefghijklmnopqrstuvwxyz")
    static let alphanumeric = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    static let identifierChars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")

    static func bool(_ rng: inout SeededRNG) -> Bool {
        Bool.random(using: &rng)
    }

    static func int(in range: ClosedRange<Int>, using rng: inout SeededRNG) -> Int {
        Int.random(in: range, using: &rng)
    }

    static func uint32(in range: ClosedRange<UInt32>, using rng: inout SeededRNG) -> UInt32 {
        UInt32.random(in: range, using: &rng)
    }

    static func int32(in range: ClosedRange<Int32>, using rng: inout SeededRNG) -> Int32 {
        Int32.random(in: range, using: &rng)
    }

    static func pick<Element>(from choices: [Element], using rng: inout SeededRNG) -> Element {
        let idx = Int.random(in: 0 ..< choices.count, using: &rng)
        return choices[idx]
    }

    static func asciiString(
        alphabet: [Character] = PropGen.alphanumeric,
        lengthRange: ClosedRange<Int> = 1 ... 12,
        using rng: inout SeededRNG
    ) -> String {
        let len = int(in: lengthRange, using: &rng)
        var out = String()
        out.reserveCapacity(len)
        for _ in 0 ..< len {
            out.append(pick(from: alphabet, using: &rng))
        }
        return out
    }

    static func randomCase(_ text: String, using rng: inout SeededRNG) -> String {
        var out = String()
        out.reserveCapacity(text.count)
        for char in text {
            let textChar = String(char)
            out.append(bool(&rng) ? textChar.uppercased() : textChar.lowercased())
        }
        return out
    }

    static func unicodeText(
        lengthRange: ClosedRange<Int> = 1 ... 12,
        using rng: inout SeededRNG
    ) -> String {
        let pool: [String] = [
            "a", "Z", "0", "_", "-", " ", "é", "ñ", "ü", "界", "中", "文", "🎮", "e\u{0301}"
        ]
        let len = int(in: lengthRange, using: &rng)
        var out = String()
        for _ in 0 ..< len {
            out.append(pick(from: pool, using: &rng))
        }
        return out
    }

    static func controlCharString(
        lengthRange: ClosedRange<Int> = 1 ... 16,
        using rng: inout SeededRNG
    ) -> String {
        let pool: [String] = [
            "a", "B", "1", " ", "\"", "\\", "\n", "\r", "\t", "\u{00}", "\u{07}", "\u{1B}", "界", "--flag"
        ]
        let len = int(in: lengthRange, using: &rng)
        var out = String()
        for _ in 0 ..< len {
            out.append(pick(from: pool, using: &rng))
        }
        return out
    }

    static func safeIdentifier(
        lengthRange: ClosedRange<Int> = 3 ... 10,
        using rng: inout SeededRNG
    ) -> String {
        let head = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let len = max(1, int(in: lengthRange, using: &rng))
        var out = String(pick(from: head, using: &rng))
        for _ in 1 ..< len {
            out.append(pick(from: identifierChars, using: &rng))
        }
        return out
    }

    static func executableName(using rng: inout SeededRNG) -> String {
        let stem = asciiString(alphabet: lowercaseAlpha, lengthRange: 3 ... 10, using: &rng)
        let ext = randomCase("exe", using: &rng)
        return "\(stem).\(ext)"
    }

    static func shrinkString(_ value: String) -> [String] {
        guard value.count > 1 else { return value.isEmpty ? [] : [""] }
        let mid = value.index(value.startIndex, offsetBy: value.count / 2)
        return [
            "",
            String(value[..<mid]),
            String(value[mid...]),
            String(value.dropLast())
        ]
    }

    static func shrinkArray<Element>(_ values: [Element]) -> [[Element]] {
        guard values.count > 1 else { return values.isEmpty ? [] : [[]] }
        let mid = values.count / 2
        return [
            [],
            Array(values.prefix(mid)),
            Array(values.suffix(values.count - mid)),
            Array(values.dropLast())
        ]
    }
}

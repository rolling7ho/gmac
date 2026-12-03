//
//  GameMatcher+Index.swift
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

extension GameMatcher {
    struct PreparedMetadata {
        let metadata: ProgramMetadata
        let exeLower: String
        let installPathLower: String?
        let exeTokens: [String]

        init(metadata: ProgramMetadata) {
            self.metadata = metadata
            self.exeLower = metadata.exeName.lowercased()
            self.installPathLower = metadata.installPath?.lowercased()
            self.exeTokens = GameMatcher.tokenizeExeName(metadata.exeName)
        }
    }

    struct GameDBIndex: @unchecked Sendable {
        static let sharedDefault = GameDBIndex(entries: GameDBLoader.loadDefaults())

        let entriesCount: Int
        let entriesBaseAddress: UnsafeRawPointer?
        let bySteamAppId: [Int: [GameDBEntry]]
        let fingerprintEntries: [GameDBEntry]
        let byExeName: [String: [GameDBEntry]]
        let searchableTokens: [[String]]

        init(entries: [GameDBEntry]) {
            self.entriesCount = entries.count
            self.entriesBaseAddress = entries.withUnsafeBufferPointer { buffer in
                buffer.baseAddress.map { UnsafeRawPointer($0) }
            }

            var steamMap: [Int: [GameDBEntry]] = [:]
            var fpEntries: [GameDBEntry] = []
            var exeMap: [String: [GameDBEntry]] = [:]
            var tokensList: [[String]] = []
            tokensList.reserveCapacity(entries.count)

            for entry in entries {
                if let appId = entry.steamAppId {
                    steamMap[appId, default: []].append(entry)
                }
                if let fingerprints = entry.exeFingerprints, !fingerprints.isEmpty {
                    fpEntries.append(entry)
                }
                if let exeNames = entry.exeNames {
                    var seenExes: Set<String> = []
                    for exeName in exeNames {
                        let lower = exeName.lowercased()
                        if seenExes.insert(lower).inserted {
                            exeMap[lower, default: []].append(entry)
                        }
                    }
                }

                var entryTokens = GameMatcher.tokenize(entry.title)
                if let aliases = entry.aliases {
                    for alias in aliases {
                        entryTokens.append(contentsOf: GameMatcher.tokenize(alias))
                    }
                }
                tokensList.append(entryTokens)
            }

            self.bySteamAppId = steamMap
            self.fingerprintEntries = fpEntries
            self.byExeName = exeMap
            self.searchableTokens = tokensList
        }

        func matches(_ entries: [GameDBEntry]) -> Bool {
            guard entries.count == entriesCount, let expectedBase = entriesBaseAddress else {
                return false
            }
            return entries.withUnsafeBufferPointer { buffer in
                buffer.baseAddress.map { UnsafeRawPointer($0) } == expectedBase
            }
        }
    }

    static func bestMatchIndexed(
        prepared: PreparedMetadata,
        index: GameDBIndex
    ) -> MatchResult? {
        if let appId = prepared.metadata.steamAppId,
           let appMatches = index.bySteamAppId[appId],
           let first = appMatches.first,
           let result = scoreEntry(prepared: prepared, entry: first),
           result.tier == .hardIdentifier {
            return result
        }

        var best: MatchResult?
        var second: MatchResult?
        var seenEntryIDs: Set<String> = []

        if prepared.metadata.fileSize != nil, prepared.metadata.peTimestamp != nil {
            for entry in index.fingerprintEntries {
                seenEntryIDs.insert(entry.id)
                guard let result = scoreEntry(prepared: prepared, entry: entry) else { continue }
                updateTopTwo(result: result, best: &best, second: &second)
            }
        }

        if let exeCandidates = index.byExeName[prepared.exeLower] {
            for entry in exeCandidates where !seenEntryIDs.contains(entry.id) {
                guard let result = scoreEntry(prepared: prepared, entry: entry) else { continue }
                updateTopTwo(result: result, best: &best, second: &second)
            }
        }

        return finalizeBestMatch(best: best, second: second)
    }

    static func bestMatchLinear(
        prepared: PreparedMetadata,
        entries: [GameDBEntry]
    ) -> MatchResult? {
        var best: MatchResult?
        var second: MatchResult?

        for entry in entries {
            guard let result = scoreEntry(prepared: prepared, entry: entry) else { continue }
            if result.tier == .hardIdentifier, result.confidence >= 1.0 {
                return result
            }
            updateTopTwo(result: result, best: &best, second: &second)
        }

        return finalizeBestMatch(best: best, second: second)
    }

    private static func updateTopTwo(
        result: MatchResult,
        best: inout MatchResult?,
        second: inout MatchResult?
    ) {
        if let currentBest = best {
            if result.confidence > currentBest.confidence {
                second = currentBest
                best = result
            } else if let currentSecond = second {
                if result.confidence > currentSecond.confidence {
                    second = result
                }
            } else {
                second = result
            }
        } else {
            best = result
        }
    }

    private static func finalizeBestMatch(best: MatchResult?, second: MatchResult?) -> MatchResult? {
        guard let top = best, top.confidence >= bestMatchMinimum else {
            return nil
        }

        // Hard identifiers always win -- no ambiguity check needed
        if top.tier == .hardIdentifier {
            return top
        }

        // Check for ambiguous close scores
        if let second, top.confidence - second.confidence < ambiguityGap {
            return nil
        }

        return top
    }

    static func matchesQuery(queryTokens: [String], tokens: [String]) -> Bool {
        for queryToken in queryTokens {
            for searchToken in tokens where searchToken.hasPrefix(queryToken) {
                return true
            }
        }
        return false
    }
}

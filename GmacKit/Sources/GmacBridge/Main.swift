//
//  Main.swift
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

import Darwin
import Foundation

@main
struct GmacBridgeMain {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        let writer = BridgeWriter()
        let router = BridgeRouter(writer: writer)

        await withTaskGroup(of: Void.self) { group in
            for await lineData in stdinLines() {
                group.addTask {
                    let decoder = JSONDecoder()
                    do {
                        let request = try decoder.decode(BridgeRequest.self, from: lineData)
                        let response = await router.handle(request)
                        writer.sendResponse(response)
                    } catch {
                        let jsonObject = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
                        let rawId = jsonObject?["id"]
                        let isBool = (rawId as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
                        let extractedID = isBool ? nil : (rawId as? Int)
                        writer.sendResponse(
                            BridgeResponse(
                                id: extractedID ?? 0,
                                result: nil,
                                error: BridgeErrorPayload(
                                    code: "parse_error",
                                    message: error.localizedDescription
                                )
                            )
                        )
                    }
                }
            }
            await group.waitForAll()
        }
        await router.cleanupPrewarmedBottles()
    }

    private static func stdinLines() -> AsyncStream<Data> {
        AsyncStream { continuation in
            DispatchQueue(label: "com.rolling7ho.GmacBridge.stdin").async {
                var buffer = Data()
                while true {
                    let chunk = FileHandle.standardInput.availableData
                    if chunk.isEmpty {
                        let trimmed = trimLine(buffer)
                        if !trimmed.isEmpty {
                            continuation.yield(trimmed)
                        }
                        continuation.finish()
                        return
                    }

                    buffer.append(chunk)
                    var readStart = buffer.startIndex
                    while let newlineIndex = buffer[readStart...].firstIndex(of: 0x0A) {
                        let rawLine = buffer[readStart ..< newlineIndex]
                        readStart = buffer.index(after: newlineIndex)
                        let trimmed = trimLine(rawLine)
                        if !trimmed.isEmpty {
                            continuation.yield(trimmed)
                        }
                    }
                    if readStart > buffer.startIndex {
                        buffer.removeSubrange(buffer.startIndex ..< readStart)
                    }
                }
            }
        }
    }

    private static func trimLine(_ data: Data) -> Data {
        guard let firstNonWS = data.firstIndex(where: { !isASCIIWhitespace($0) }),
              let lastNonWS = data.lastIndex(where: { !isASCIIWhitespace($0) })
        else {
            return Data()
        }
        return Data(data[firstNonWS ... lastNonWS])
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }
}

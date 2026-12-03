//
//  Section.swift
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

/// Intentionally not marked public to avoid Swift 6 redundant access modifiers.
/// Nested types remain public to preserve the API surface.
extension PEFile {
    /// Section Table (Section Headers)
    ///
    /// https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#section-table-section-headers
    public struct Section: Hashable, Equatable, Sendable {
        public let name: String
        public let virtualSize: UInt32
        public let virtualAddress: UInt32
        public let sizeOfRawData: UInt32
        public let pointerToRawData: UInt32
        public let pointerToRelocations: UInt32
        public let pointerToLinenumbers: UInt32
        public let numberOfRelocations: UInt16
        public let numberOfLineNumbers: UInt16
        public let characteristics: UInt32

        init?(handle: FileHandle, offset: UInt64) {
            guard let data = handle.readBytes(at: offset, count: 40) else {
                return nil
            }
            self.init(data: data, baseOffset: 0)
        }

        init(data: Data, baseOffset: Int) {
            let nameSlice = data.subdata(in: baseOffset ..< min(data.count, baseOffset + 8))
            let rawName = String(data: nameSlice, encoding: .utf8) ?? String()
            self.name = rawName.replacingOccurrences(of: "\0", with: "")
            self.virtualSize = data.readLittleEndian(UInt32.self, at: baseOffset + 8) ?? 0
            self.virtualAddress = data.readLittleEndian(UInt32.self, at: baseOffset + 12) ?? 0
            self.sizeOfRawData = data.readLittleEndian(UInt32.self, at: baseOffset + 16) ?? 0
            self.pointerToRawData = data.readLittleEndian(UInt32.self, at: baseOffset + 20) ?? 0
            self.pointerToRelocations = data.readLittleEndian(UInt32.self, at: baseOffset + 24) ?? 0
            self.pointerToLinenumbers = data.readLittleEndian(UInt32.self, at: baseOffset + 28) ?? 0
            self.numberOfRelocations = data.readLittleEndian(UInt16.self, at: baseOffset + 32) ?? 0
            self.numberOfLineNumbers = data.readLittleEndian(UInt16.self, at: baseOffset + 34) ?? 0
            self.characteristics = data.readLittleEndian(UInt32.self, at: baseOffset + 36) ?? 0
        }
    }
}

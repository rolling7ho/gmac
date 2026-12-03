//
//  COFFFileHeader.swift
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
    /// COFF File Header (Object and Image)
    ///
    /// https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#coff-file-header-object-and-image
    public struct COFFFileHeader: Hashable, Equatable, Sendable {
        public let machine: UInt16
        public let numberOfSections: UInt16
        public let timeDateStamp: Date
        public let pointerToSymbolTable: UInt32
        public let numberOfSymbols: UInt32
        public let sizeOfOptionalHeader: UInt16
        public let characteristics: UInt16

        init(handle: FileHandle, offset: UInt64) {
            let data = handle.readBytes(at: offset + 4, count: 20) ?? Data()
            self.machine = data.readLittleEndian(UInt16.self, at: 0) ?? 0
            self.numberOfSections = data.readLittleEndian(UInt16.self, at: 2) ?? 0
            let timeDateStamp = data.readLittleEndian(UInt32.self, at: 4) ?? 0
            self.timeDateStamp = Date(timeIntervalSince1970: TimeInterval(timeDateStamp))
            self.pointerToSymbolTable = data.readLittleEndian(UInt32.self, at: 8) ?? 0
            self.numberOfSymbols = data.readLittleEndian(UInt32.self, at: 12) ?? 0
            self.sizeOfOptionalHeader = data.readLittleEndian(UInt16.self, at: 16) ?? 0
            self.characteristics = data.readLittleEndian(UInt16.self, at: 18) ?? 0
        }
    }
}

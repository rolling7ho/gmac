//
//  OptionalHeader.swift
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
    /// Optional Header
    ///
    /// https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#optional-header-image-only
    public struct OptionalHeader: Hashable, Equatable, Sendable {
        // Standard Fields

        public let magic: Magic
        public let majorLinkerVersion: UInt8
        public let minorLinkerVersion: UInt8
        public let sizeOfCode: UInt32
        public let sizeOfInitializedData: UInt32
        public let sizeOfUninitializedData: UInt32
        public let addressOfEntryPoint: UInt32
        public let baseOfCode: UInt32
        public let baseOfData: UInt32?

        // Windows-Specific Fields

        public let imageBase: UInt64
        public let sectionAlignment: UInt32
        public let fileAlignment: UInt32
        public let majorOperatingSystemVersion: UInt16
        public let minorOperatingSystemVersion: UInt16
        public let majorImageVersion: UInt16
        public let minorImageVersion: UInt16
        public let majorSubsystemVersion: UInt16
        public let minorSubsystemVersion: UInt16
        public let win32VersionValue: UInt32
        public let sizeOfImage: UInt32
        public let sizeOfHeaders: UInt32
        public let checkSum: UInt32
        public let subsystem: UInt16
        public let dllCharacteristics: UInt16
        public let sizeOfStackReserve: UInt32
        public let sizeOfStackCommit: UInt32
        public let sizeOfHeapReserve: UInt32
        public let sizeOfHeapCommit: UInt32
        public let loaderFlags: UInt32
        public let numberOfRvaAndSizes: UInt32

        init?(handle: FileHandle, offset: UInt64) {
            let magicProbe = handle.readBytes(at: offset, count: 2) ?? Data()
            let rawMagic = magicProbe.readLittleEndian(UInt16.self, at: 0) ?? 0
            let magic = Magic(rawValue: rawMagic) ?? .unknown
            let headerSize = magic == .pe32Plus ? 112 : 96
            let data = handle.readBytes(at: offset, count: headerSize) ?? Data()
            self.magic = magic
            self.majorLinkerVersion = data.readLittleEndian(UInt8.self, at: 2) ?? 0
            self.minorLinkerVersion = data.readLittleEndian(UInt8.self, at: 3) ?? 0
            self.sizeOfCode = data.readLittleEndian(UInt32.self, at: 4) ?? 0
            self.sizeOfInitializedData = data.readLittleEndian(UInt32.self, at: 8) ?? 0
            self.sizeOfUninitializedData = data.readLittleEndian(UInt32.self, at: 12) ?? 0
            self.addressOfEntryPoint = data.readLittleEndian(UInt32.self, at: 16) ?? 0
            self.baseOfCode = data.readLittleEndian(UInt32.self, at: 20) ?? 0

            switch magic {
            case .pe32Plus:
                // PE32+ does not contain this field; an 8-byte ImageBase follows BaseOfCode.
                self.baseOfData = nil
                self.imageBase = data.readLittleEndian(UInt64.self, at: 24) ?? 0
            default:
                self.baseOfData = data.readLittleEndian(UInt32.self, at: 24) ?? 0
                let imageBase = data.readLittleEndian(UInt32.self, at: 28) ?? 0
                self.imageBase = UInt64(imageBase)
            }

            self.sectionAlignment = data.readLittleEndian(UInt32.self, at: 32) ?? 0
            self.fileAlignment = data.readLittleEndian(UInt32.self, at: 36) ?? 0
            self.majorOperatingSystemVersion = data.readLittleEndian(UInt16.self, at: 40) ?? 0
            self.minorOperatingSystemVersion = data.readLittleEndian(UInt16.self, at: 42) ?? 0
            self.majorImageVersion = data.readLittleEndian(UInt16.self, at: 44) ?? 0
            self.minorImageVersion = data.readLittleEndian(UInt16.self, at: 46) ?? 0
            self.majorSubsystemVersion = data.readLittleEndian(UInt16.self, at: 48) ?? 0
            self.minorSubsystemVersion = data.readLittleEndian(UInt16.self, at: 50) ?? 0
            self.win32VersionValue = data.readLittleEndian(UInt32.self, at: 52) ?? 0
            self.sizeOfImage = data.readLittleEndian(UInt32.self, at: 56) ?? 0
            self.sizeOfHeaders = data.readLittleEndian(UInt32.self, at: 60) ?? 0
            self.checkSum = data.readLittleEndian(UInt32.self, at: 64) ?? 0
            self.subsystem = data.readLittleEndian(UInt16.self, at: 68) ?? 0
            self.dllCharacteristics = data.readLittleEndian(UInt16.self, at: 70) ?? 0
            let isPlus = magic == .pe32Plus
            self.sizeOfStackReserve = isPlus ? UInt32(clamping: data.readLittleEndian(UInt64.self, at: 72) ?? 0)
                : (data.readLittleEndian(UInt32.self, at: 72) ?? 0)
            self.sizeOfStackCommit = isPlus ? UInt32(clamping: data.readLittleEndian(UInt64.self, at: 80) ?? 0)
                : (data.readLittleEndian(UInt32.self, at: 76) ?? 0)
            self.sizeOfHeapReserve = isPlus ? UInt32(clamping: data.readLittleEndian(UInt64.self, at: 88) ?? 0)
                : (data.readLittleEndian(UInt32.self, at: 80) ?? 0)
            self.sizeOfHeapCommit = isPlus ? UInt32(clamping: data.readLittleEndian(UInt64.self, at: 96) ?? 0)
                : (data.readLittleEndian(UInt32.self, at: 84) ?? 0)
            self.loaderFlags = data.readLittleEndian(UInt32.self, at: isPlus ? 104 : 88) ?? 0
            self.numberOfRvaAndSizes = data.readLittleEndian(UInt32.self, at: isPlus ? 108 : 92) ?? 0
        }
    }
}

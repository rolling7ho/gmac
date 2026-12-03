//
//  ResourceDirectoryEntry.swift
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

/// The directory entries make up the rows of a table.
///
/// https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#resource-directory-entries
public enum ResourceDirectoryEntry {
    public struct ID { // swiftlint:disable:this type_name
        public let type: ResourceType
        private let rawOffset: UInt32

        init(handle: FileHandle, offset: UInt64) {
            let data = handle.readBytes(at: offset, count: 8) ?? Data()
            self.init(data: data, baseOffset: 0)
        }

        init(data: Data, baseOffset: Int) {
            let rawType = data.readLittleEndian(UInt32.self, at: baseOffset) ?? 0
            self.type = ResourceType(rawValue: rawType) ?? .unknown
            self.rawOffset = data.readLittleEndian(UInt32.self, at: baseOffset + 4) ?? 0
        }

        /// Check if the entry is a directory entry
        var isDirectory: Bool {
            (rawOffset & 0x8000_0000) != 0
        }

        /// The offset of the entry
        var offset: UInt32 {
            if isDirectory {
                rawOffset & 0x7FFF_FFFF
            } else {
                rawOffset
            }
        }
    }
}

//
//  PortableExecutable.swift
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

import AppKit
import Foundation
import os.log

private let logger = Logger(subsystem: Bundle.gmacBundleIdentifier, category: "PortableExecutable")

/// An error that occurred while parsing a PE file.
public struct PEError: Error {
    /// A human-readable description of the error.
    public let message: String

    /// Error indicating the file is not a valid PE executable.
    static let invalidPEFile = PEError(message: "Invalid PE file")
}

/// The processor architecture of a Windows executable.
///
/// This enum represents the target architecture for a PE file,
/// which determines whether it's a 32-bit or 64-bit executable.
public enum Architecture: Hashable {
    /// 32-bit x86 architecture (PE32).
    case x32
    /// 64-bit x86-64 architecture (PE32+).
    case x64
    /// Unknown or unsupported architecture.
    case unknown

    /// Returns a human-readable string representation of the architecture.
    ///
    /// - Returns: "32-bit", "64-bit", or `nil` for unknown architectures.
    public func toString() -> String? {
        switch self {
        case .x32:
            "32-bit"
        case .x64:
            "64-bit"
        default:
            nil
        }
    }
}

/// A parser for Microsoft Portable Executable (PE) files.
///
/// `PEFile` reads and parses Windows executable files (.exe, .dll) to extract
/// metadata, icons, and architecture information. This is used by Gmac to
/// display program information and icons in the UI.
///
/// ## Overview
///
/// The PE format is the standard executable format for Windows. This struct
/// parses the key headers and sections needed to:
/// - Determine if a file is 32-bit or 64-bit
/// - Extract embedded icons for display
/// - Read the resource section for additional metadata
///
/// ## Example
///
/// ```swift
/// let peFile = try PEFile(url: executableURL)
/// print("Architecture: \(peFile.architecture.toString() ?? "unknown")")
///
/// if let icon = peFile.bestIcon() {
///     // Use icon in UI
/// }
/// ```
///
/// ## Topics
///
/// ### File Information
/// - ``url``
/// - ``architecture``
///
/// ### PE Headers
/// - ``coffFileHeader``
/// - ``optionalHeader``
/// - ``sections``
///
/// ### Resources
/// - ``rsrc``
/// - ``bestIcon()``
///
/// ## See Also
/// - [PE Format Documentation](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
public struct PEFile: Hashable, Equatable, Sendable {
    /// The URL to the PE file on disk.
    public let url: URL
    /// The COFF file header containing machine type and section count.
    public let coffFileHeader: COFFFileHeader
    /// The optional header containing the magic number and image base.
    ///
    /// This header is optional in COFF object files but always present
    /// in executable images.
    public let optionalHeader: OptionalHeader?
    /// The section table containing headers for each section.
    public let sections: [Section]

    /// Creates a PEFile from an optional URL.
    ///
    /// - Parameter url: The URL to the PE file, or `nil`.
    /// - Returns: A parsed `PEFile`, or `nil` if the URL was `nil`.
    /// - Throws: ``PEError`` if the file is not a valid PE executable.
    public init?(url: URL?) throws {
        guard let url else { return nil }
        try self.init(url: url)
    }

    /// Creates a PEFile by parsing the executable at the given URL.
    ///
    /// This initializer reads and parses the PE headers from the file.
    /// It validates the PE signature and extracts the COFF header,
    /// optional header, and section table.
    ///
    /// - Parameter url: The URL to the PE file.
    /// - Throws: ``PEError/invalidPEFile`` if the file is not a valid PE executable.
    public init(url: URL) throws {
        self.url = url
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer {
            try? fileHandle.close()
        }

        // (0x3C) Pointer to PE Header
        guard let peOffset = fileHandle.extract(UInt32.self, offset: 0x3C) else {
            throw PEError.invalidPEFile
        }
        var offset = UInt64(peOffset)
        guard let peHeader = fileHandle.extract(UInt32.self, offset: offset) else {
            throw PEError.invalidPEFile
        }
        // Check signature ("PE\0\0")
        guard peHeader.bigEndian == 0x5045_0000 else {
            throw PEError.invalidPEFile
        }

        let coffFileHeader = COFFFileHeader(handle: fileHandle, offset: offset)
        offset += 24 // Size of COFFHeader
        self.coffFileHeader = coffFileHeader

        if coffFileHeader.sizeOfOptionalHeader > 0 {
            self.optionalHeader = OptionalHeader(handle: fileHandle, offset: offset)
            offset += UInt64(coffFileHeader.sizeOfOptionalHeader)
        } else {
            self.optionalHeader = nil
        }

        var sections: [Section] = []
        let sectionCount = Int(coffFileHeader.numberOfSections)
        if sectionCount > 0, sectionCount <= 256,
           let sectionTableData = fileHandle.readBytes(at: offset, count: sectionCount * 40),
           sectionTableData.count >= 40 {
            let readableSections = min(sectionCount, sectionTableData.count / 40)
            sections.reserveCapacity(sectionCount)
            for idx in 0 ..< readableSections {
                sections.append(Section(data: sectionTableData, baseOffset: idx * 40))
            }
            for idx in readableSections ..< sectionCount {
                if let section = Section(handle: fileHandle, offset: offset + UInt64(idx) * 40) {
                    sections.append(section)
                }
            }
        } else {
            for _ in 0 ..< sectionCount {
                if let section = Section(handle: fileHandle, offset: offset) {
                    sections.append(section)
                }
                offset += 40 // Size of Section
            }
        }
        self.sections = sections
    }

    /// The ``Architecture`` of the executable
    public var architecture: Architecture {
        switch optionalHeader?.magic {
        case .pe32:
            .x32
        case .pe32Plus:
            .x64
        default:
            .unknown
        }
    }

    /// Read the resource section
    ///
    /// - Parameters:
    ///   - handle: The `FileHandle` to read the resource table section from.
    ///   - types: Only read entrys of the given types. Only applies to the root table. Default includes all types.
    /// - Returns: The resource table section
    private func rsrc(handle: FileHandle, types: [ResourceType] = ResourceType.allCases) -> ResourceDirectoryTable? {
        if let resourceSection = sections.first(where: { $0.name == ".rsrc" }) {
            ResourceDirectoryTable(
                handle: handle,
                pointerToRawData: UInt64(resourceSection.pointerToRawData),
                types: types,
                fileName: url.lastPathComponent
            )
        } else {
            nil
        }
    }

    /// The Resource Directory Table
    public var rsrc: ResourceDirectoryTable? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer {
            try? handle.close()
        }

        return rsrc(handle: handle)
    }

    /// The best icon for this executable
    /// - Returns: An `NSImage` if there is a renderable icon in the resource directory table
    public func bestIcon() -> NSImage? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer {
            try? handle.close()
        }

        guard let rsrc = rsrc(handle: handle, types: [.icon]) else { return nil }
        // `url` is in scope here, so attach the file's display name to icon-parse
        // logs for triage. Numeric offsets and the error description are marked
        // `.public` (none are PII) so they aren't redacted in os_log output.
        let fileName = url.lastPathComponent
        let candidates = Self.sortedIconCandidates(
            entries: rsrc.allEntries,
            sections: sections,
            handle: handle,
            fileName: fileName
        )

        for candidate in candidates {
            if let image = Self.decodeIconCandidate(candidate, handle: handle, fileName: fileName),
               image.isValid {
                return image
            }
        }

        // No renderable icon. Return nil (not a blank NSImage) so callers can
        // fall back to a system icon instead of rendering an empty tile.
        return nil
    }

    private enum IconCandidatePayload {
        case dib(BitmapInfoHeader)
        case rawData
    }

    private struct IconCandidate {
        let entry: ResourceDataEntry
        let offset: UInt64
        let estimatedHeight: Int
        let payload: IconCandidatePayload
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private static func sortedIconCandidates(
        entries: [ResourceDataEntry],
        sections: [Section],
        handle: FileHandle,
        fileName: String
    ) -> [IconCandidate] {
        var candidates: [IconCandidate] = []
        candidates.reserveCapacity(entries.count)

        for entry in entries {
            guard let resolvedOffset = entry.resolveRVA(sections: sections) else {
                logger.notice("Skipping icon entry with unresolvable RVA in \(fileName, privacy: .public)")
                continue
            }
            let offset = UInt64(resolvedOffset)
            let headerData = handle.readBytes(at: offset, count: 40) ?? Data()

            if headerData.count >= 24, headerData.prefix(8).elementsEqual(pngSignature),
               let pngHeight = headerData.readBigEndian(UInt32.self, at: 20) {
                candidates.append(IconCandidate(
                    entry: entry,
                    offset: offset,
                    estimatedHeight: Int(clamping: pngHeight),
                    payload: .rawData
                ))
                continue
            }

            let bitmapInfo = BitmapInfoHeader(data: headerData)
            if bitmapInfo.size != 40 {
                candidates.append(IconCandidate(
                    entry: entry,
                    offset: offset,
                    estimatedHeight: -1,
                    payload: .rawData
                ))
            } else if bitmapInfo.colorFormat != .unknown {
                let estimatedHeight = Int(clamping: bitmapInfo.height.magnitude / 2)
                candidates.append(IconCandidate(
                    entry: entry,
                    offset: offset,
                    estimatedHeight: estimatedHeight,
                    payload: .dib(bitmapInfo)
                ))
            }
        }

        return candidates.sorted { $0.estimatedHeight > $1.estimatedHeight }
    }

    private static func decodeIconCandidate(
        _ candidate: IconCandidate,
        handle: FileHandle,
        fileName: String
    ) -> NSImage? {
        switch candidate.payload {
        case .rawData:
            guard candidate.entry.size > 0, candidate.entry.size <= 16 * 1_024 * 1_024 else {
                return nil
            }
            do {
                try handle.seek(toOffset: candidate.offset)
                if let iconData = try handle.read(upToCount: Int(candidate.entry.size)) {
                    if let rep = NSBitmapImageRep(data: iconData) {
                        let image = NSImage(size: rep.size)
                        image.addRepresentation(rep)
                        return image
                    }
                    logger.notice("Skipping undecodable icon data in \(fileName, privacy: .public)")
                }
            } catch {
                let reason = error.localizedDescription
                logger.error(
                    "Failed to read icon data in \(fileName, privacy: .public): \(reason, privacy: .public)"
                )
            }
            return nil

        case let .dib(bitmapInfo):
            // Widen before adding: `offset` is derived from file-controlled
            // fields and can be near UInt32.max, so a 32-bit sum can trap.
            let image = bitmapInfo.renderBitmap(
                handle: handle,
                offset: candidate.offset + UInt64(bitmapInfo.size)
            )
            if image == nil {
                logger.notice("Rejecting icon bitmap with malformed header in \(fileName, privacy: .public)")
            }
            return image
        }
    }
}

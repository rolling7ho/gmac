//
//  ArtworkDataURLCache.swift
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

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Caches encoded artwork between summary requests.
///
/// Every browse re-read and base64-encoded the same header, capsule and logo
/// for every game, which for a large library moved tens of megabytes through
/// the main process each time. An entry is reused until the file's size or
/// modification date changes.
///
/// The encoding also bounds the image's longest edge. The summary ships up to
/// three images per installed game, and full-resolution art made the payload
/// grow with the library rather than with what the screens draw.
final class ArtworkDataURLCache: @unchecked Sendable {
    private struct Entry {
        let size: Int
        let modified: Date?
        let value: String?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func value(for url: URL, maxBytes: Int, maxPixelSize: Int) -> String? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = values?.contentModificationDate
        let key = url.path(percentEncoded: false)

        lock.lock()
        let cached = entries[key]
        lock.unlock()

        if let cached, cached.size == size, cached.modified == modified {
            return cached.value
        }

        let value = Self.encode(url, size: size, maxBytes: maxBytes, maxPixelSize: maxPixelSize)
        lock.lock()
        if entries.count > 4_096 {
            entries.removeAll(keepingCapacity: true)
        }
        entries[key] = Entry(size: size, modified: modified, value: value)
        lock.unlock()
        return value
    }

    /// Decodes the source at a bounded size and re-encodes it, rather than
    /// base64-encoding the file as stored.
    private static func encode(_ url: URL, size: Int, maxBytes: Int, maxPixelSize: Int) -> String? {
        guard size > 0, size <= maxBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, thumbnailOptions as CFDictionary
        )
        else {
            return nil
        }

        // Logos keep their alpha channel; everything else becomes JPEG.
        let isPNG = url.pathExtension.lowercased() == "png"
        let type: UTType = isPNG ? .png : .jpeg
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, type.identifier as CFString, 1, nil
        )
        else {
            return nil
        }
        let imageOptions: [CFString: Any] = isPNG
            ? [:]
            : [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, imageOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }

        let mimeType = isPNG ? "image/png" : "image/jpeg"
        return "data:\(mimeType);base64,\((output as Data).base64EncodedString())"
    }
}

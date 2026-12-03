//
//  BitmapInfo.swift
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

public struct BitmapInfoHeader: Hashable {
    public let size: UInt32
    public let width: Int32
    public let height: Int32
    public let planes: UInt16
    public let bitCount: UInt16
    public let compression: BitmapCompression
    public let sizeImage: UInt32
    public let xPelsPerMeter: Int32
    public let yPelsPerMeter: Int32
    public let clrUsed: UInt32
    public let clrImportant: UInt32

    public let originDirection: BitmapOriginDirection
    public let colorFormat: ColorFormat

    /// Largest icon edge we will render. Real Windows icons top out at 256px;
    /// 1024 is a generous ceiling. width/height are file-controlled and can be
    /// near Int32.max in a crafted file, which would otherwise drive an
    /// effectively unbounded allocation and pixel loop (a denial-of-service).
    private static let maxDimension: Int32 = 1_024

    /// Upper bound on the color-table length we will read. A palette never
    /// exceeds 256 entries; `clrUsed` is file-controlled and can claim billions.
    private static let maxColorTableEntries: UInt32 = 256

    init(handle: FileHandle, offset: UInt64) {
        let headerData = handle.readBytes(at: offset, count: 40) ?? Data()
        self.init(data: headerData)
    }

    init(data: Data) {
        self.size = data.readLittleEndian(UInt32.self, at: 0) ?? 0
        self.width = data.readLittleEndian(Int32.self, at: 4) ?? 0
        let parsedHeight = data.readLittleEndian(Int32.self, at: 8) ?? 0
        self.height = parsedHeight
        self.planes = data.readLittleEndian(UInt16.self, at: 12) ?? 0
        let parsedBitCount = data.readLittleEndian(UInt16.self, at: 14) ?? 0
        self.bitCount = parsedBitCount
        self.compression = BitmapCompression(rawValue: data.readLittleEndian(UInt32.self, at: 16) ?? 0) ?? .rgb
        self.sizeImage = data.readLittleEndian(UInt32.self, at: 20) ?? 0
        self.xPelsPerMeter = data.readLittleEndian(Int32.self, at: 24) ?? 0
        self.yPelsPerMeter = data.readLittleEndian(Int32.self, at: 28) ?? 0
        self.clrUsed = data.readLittleEndian(UInt32.self, at: 32) ?? 0
        self.clrImportant = data.readLittleEndian(UInt32.self, at: 36) ?? 0

        self.originDirection = parsedHeight < 0 ? .upperLeft : .bottomLeft
        self.colorFormat = ColorFormat(rawValue: parsedBitCount) ?? .unknown
    }

    func renderBitmap(handle: FileHandle, offset: UInt64) -> NSImage? {
        // Reject crafted dimensions before allocating or looping. width/height
        // come straight from the file and can be non-positive or near Int32.max.
        // magnitude rather than abs: abs(Int32.min) has no representable
        // result and traps, and a crafted icon can carry exactly that value.
        let actualHeight = height.magnitude
        guard width > 0, actualHeight > 0,
              width <= Self.maxDimension, actualHeight <= UInt32(Self.maxDimension)
        else {
            return nil
        }
        // A bitmap palette never legitimately exceeds 256 entries. Clamping a
        // larger clrUsed would leave the read cursor inside the palette when the
        // pixel loop starts, silently rendering garbage — reject it as malformed.
        guard clrUsed <= Self.maxColorTableEntries else {
            return nil
        }

        var cursor = offset
        let colorTable = buildColorTable(offset: &cursor, handle: handle)

        let rows = Int(actualHeight / 2)
        let cols = Int(width)
        let bytesPerPixel = Self.bytesPerPixel(for: colorFormat)

        guard rows > 0, cols > 0, bytesPerPixel > 0 else {
            return nil
        }

        let totalPixels = rows * cols
        let expectedBytes = totalPixels * bytesPerPixel
        let raw = handle.readBytes(at: cursor, count: expectedBytes) ?? Data()
        let zeroPixel = ColorQuad(red: 0, green: 0, blue: 0, alpha: 0)
        var pixels = [ColorQuad](repeating: zeroPixel, count: totalPixels)
        let upperLeft = originDirection == .upperLeft

        raw.withUnsafeBytes { rawBuffer in
            let src = rawBuffer.bindMemory(to: UInt8.self)
            let srcCount = src.count
            pixels.withUnsafeMutableBufferPointer { dst in
                Self.decodePixels(
                    colorFormat: colorFormat,
                    src: src,
                    srcCount: srcCount,
                    dst: dst,
                    rows: rows,
                    cols: cols,
                    bytesPerPixel: bytesPerPixel,
                    upperLeft: upperLeft,
                    colorTable: colorTable
                )
            }
        }

        return constructImage(pixels: pixels)
    }

    private static func bytesPerPixel(for colorFormat: ColorFormat) -> Int {
        switch colorFormat {
        case .indexed8:
            1
        case .sampled16:
            2
        case .sampled24:
            3
        case .sampled32:
            4
        case .indexed1, .indexed2, .indexed4, .unknown:
            0
        }
    }

    // swiftlint:disable:next function_parameter_count cyclomatic_complexity
    private static func decodePixels(
        colorFormat: ColorFormat,
        src: UnsafeBufferPointer<UInt8>,
        srcCount: Int,
        dst: UnsafeMutableBufferPointer<ColorQuad>,
        rows: Int,
        cols: Int,
        bytesPerPixel: Int,
        upperLeft: Bool,
        colorTable: [ColorQuad]
    ) {
        let rowBytes = cols * bytesPerPixel
        for row in 0 ..< rows {
            let destRowStart = (upperLeft ? row : (rows - 1 - row)) * cols
            let srcRowStart = row * rowBytes
            switch colorFormat {
            case .sampled32:
                for col in 0 ..< cols {
                    let srcOffset = srcRowStart + col * 4
                    let blue = srcOffset < srcCount ? src[srcOffset] : 0
                    let green = srcOffset + 1 < srcCount ? src[srcOffset + 1] : 0
                    let red = srcOffset + 2 < srcCount ? src[srcOffset + 2] : 0
                    let alpha = srcOffset + 3 < srcCount ? src[srcOffset + 3] : 0
                    dst[destRowStart + col] = ColorQuad(red: red, green: green, blue: blue, alpha: alpha)
                }
            case .sampled24:
                for col in 0 ..< cols {
                    let srcOffset = srcRowStart + col * 3
                    let blue = srcOffset < srcCount ? src[srcOffset] : 0
                    let green = srcOffset + 1 < srcCount ? src[srcOffset + 1] : 0
                    let red = srcOffset + 2 < srcCount ? src[srcOffset + 2] : 0
                    dst[destRowStart + col] = ColorQuad(red: red, green: green, blue: blue, alpha: 255)
                }
            case .sampled16:
                for col in 0 ..< cols {
                    let srcOffset = srcRowStart + col * 2
                    let sample: UInt16 = if srcOffset + 1 < srcCount {
                        UInt16(src[srcOffset]) | (UInt16(src[srcOffset + 1]) << 8)
                    } else {
                        0
                    }
                    let red = UInt8(sample & 0x001F)
                    let green = UInt8((sample & 0x03E0) >> 5)
                    let blue = UInt8((sample & 0x7C00) >> 10)
                    dst[destRowStart + col] = ColorQuad(red: red, green: green, blue: blue, alpha: 255)
                }
            case .indexed8:
                let tableCount = colorTable.count
                for col in 0 ..< cols {
                    let srcOffset = srcRowStart + col
                    let index = srcOffset < srcCount ? Int(src[srcOffset]) : 0
                    if index < tableCount {
                        dst[destRowStart + col] = colorTable[index]
                    }
                }
            case .indexed1, .indexed2, .indexed4, .unknown:
                break
            }
        }
    }

    func buildColorTable(offset: inout UInt64, handle: FileHandle) -> [ColorQuad] {
        // renderBitmap rejects clrUsed above the cap before calling this; the
        // clamp is a backstop so a future caller can't loop unbounded either.
        let entryCount = Int(min(clrUsed, Self.maxColorTableEntries))
        guard entryCount > 0 else {
            return []
        }

        let byteCount = UInt64(entryCount) * 4
        guard offset <= UInt64.max - byteCount else {
            return []
        }
        let raw = handle.readBytes(at: offset, count: entryCount * 4) ?? Data()
        offset += byteCount

        var colorTable: [ColorQuad] = []
        colorTable.reserveCapacity(entryCount)
        raw.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            let count = bytes.count
            for idx in 0 ..< entryCount {
                let base = idx * 4
                let blue = base < count ? bytes[base] : 0
                let green = base + 1 < count ? bytes[base + 1] : 0
                let red = base + 2 < count ? bytes[base + 2] : 0
                colorTable.append(ColorQuad(
                    red: red,
                    green: green,
                    blue: blue,
                    alpha: Int(red) + Int(green) + Int(blue) == 0 ? 0 : 255
                ))
            }
        }

        return colorTable
    }

    func constructImage(pixels: [ColorQuad]) -> NSImage? {
        var pixels = pixels

        if !pixels.isEmpty {
            let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
            let quadStride = MemoryLayout<ColorQuad>.stride

            if let providerRef = CGDataProvider(data: Data(
                bytes: &pixels,
                count: pixels.count * quadStride
            ) as CFData) {
                if let cgImg = CGImage(
                    width: Int(width),
                    height: Int(height.magnitude / 2),
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: Int(width) * quadStride,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: bitmapInfo,
                    provider: providerRef,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                ) {
                    return NSImage(cgImage: cgImg, size: .zero)
                }
            }
        }

        return nil
    }
}

public struct ColorQuad {
    var red: UInt8
    var green: UInt8
    var blue: UInt8
    var alpha: UInt8
}

public enum BitmapCompression: UInt32 {
    case rgb = 0x0000
    case rle8 = 0x0001
    case rle4 = 0x0002
    case bitfields = 0x0003
    case jpeg = 0x0004
    case png = 0x0005
    case alphaBitfields = 0x0006
    case cmyk = 0x000B
    case cmykRle8 = 0x000C
    case cmykRle4 = 0x000D
}

public enum BitmapOriginDirection {
    case bottomLeft
    case upperLeft
}

public enum ColorFormat: UInt16 {
    case unknown = 0
    case indexed1 = 1
    case indexed2 = 2
    case indexed4 = 4
    case indexed8 = 8
    case sampled16 = 16
    case sampled24 = 24
    case sampled32 = 32
}

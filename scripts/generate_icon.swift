import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func renderIconPNGData(size: Int) throws -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "SlovoIcon", code: 1)
    }

    let padding = s * 0.08
    let iconRect = CGRect(x: padding, y: padding, width: s - 2 * padding, height: s - 2 * padding)
    let cornerRadius = s * 0.22
    let bgPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Background shadow + base fill
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: rgba(0, 0, 0, 0.32))
    ctx.addPath(bgPath)
    ctx.setFillColor(rgba(0.14, 0.25, 0.72))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient background
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        rgba(0.15, 0.24, 0.68),
        rgba(0.24, 0.48, 0.94)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: iconRect.minX, y: iconRect.minY),
            end: CGPoint(x: iconRect.maxX, y: iconRect.maxY),
            options: []
        )
    }

    // Back flashcard
    let backCardRect = CGRect(x: s * 0.27, y: s * 0.30, width: s * 0.50, height: s * 0.44)
    ctx.saveGState()
    ctx.translateBy(x: backCardRect.midX, y: backCardRect.midY)
    ctx.rotate(by: -0.10)
    ctx.translateBy(x: -backCardRect.midX, y: -backCardRect.midY)
    let backPath = CGPath(roundedRect: backCardRect, cornerWidth: s * 0.06, cornerHeight: s * 0.06, transform: nil)
    ctx.addPath(backPath)
    ctx.setFillColor(rgba(1, 1, 1, 0.28))
    ctx.fillPath()
    ctx.restoreGState()

    // Front flashcard
    let frontCardRect = CGRect(x: s * 0.23, y: s * 0.24, width: s * 0.54, height: s * 0.48)
    let frontPath = CGPath(roundedRect: frontCardRect, cornerWidth: s * 0.065, cornerHeight: s * 0.065, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: rgba(0, 0, 0, 0.22))
    ctx.addPath(frontPath)
    ctx.setFillColor(rgba(1, 1, 1, 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // Card content lines
    let line1 = CGRect(x: s * 0.31, y: s * 0.55, width: s * 0.32, height: s * 0.055)
    ctx.addPath(CGPath(roundedRect: line1, cornerWidth: s * 0.025, cornerHeight: s * 0.025, transform: nil))
    ctx.setFillColor(rgba(0.16, 0.34, 0.80))
    ctx.fillPath()

    let line2 = CGRect(x: s * 0.31, y: s * 0.44, width: s * 0.38, height: s * 0.042)
    ctx.addPath(CGPath(roundedRect: line2, cornerWidth: s * 0.02, cornerHeight: s * 0.02, transform: nil))
    ctx.setFillColor(rgba(0.55, 0.65, 0.82, 0.85))
    ctx.fillPath()

    let line3 = CGRect(x: s * 0.31, y: s * 0.35, width: s * 0.24, height: s * 0.038)
    ctx.addPath(CGPath(roundedRect: line3, cornerWidth: s * 0.019, cornerHeight: s * 0.019, transform: nil))
    ctx.setFillColor(rgba(0.96, 0.77, 0.14, 0.95))
    ctx.fillPath()

    ctx.restoreGState()

    let mutableData = NSMutableData()
    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "SlovoIcon", code: 2)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "SlovoIcon", code: 3)
    }
    return mutableData as Data
}

func appendBigEndianUInt32(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (tag, pixels) in chunks {
    let png = try renderIconPNGData(size: pixels)
    body.append(contentsOf: tag.utf8)
    appendBigEndianUInt32(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data("icns".utf8)
appendBigEndianUInt32(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputIcnsPath), options: .atomic)
print("Generated icon at \(outputIcnsPath)")

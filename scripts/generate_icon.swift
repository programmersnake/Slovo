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

    // Base drop shadow + rounded squircle
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.022), blur: s * 0.045, color: rgba(0, 0, 0, 0.34))
    ctx.addPath(bgPath)
    ctx.setFillColor(rgba(0.086, 0.137, 0.353)) // #16235A
    ctx.fillPath()
    ctx.restoreGState()

    // 3-stop diagonal gradient (#16235A -> #1D4ED8 -> #0A84FF) + ambient glow
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        rgba(0.086, 0.137, 0.353), // #16235A
        rgba(0.114, 0.306, 0.847), // #1D4ED8
        rgba(0.039, 0.518, 1.000)  // #0A84FF
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
            end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
            options: []
        )
    }

    let glowColors = [
        rgba(1, 1, 1, 0.18),
        rgba(1, 1, 1, 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let glowCenter = CGPoint(x: iconRect.minX + iconRect.width * 0.28, y: iconRect.maxY - iconRect.height * 0.24)
        ctx.drawRadialGradient(
            glow,
            startCenter: glowCenter,
            startRadius: 0,
            endCenter: glowCenter,
            endRadius: iconRect.width * 0.65,
            options: []
        )
    }

    // Tilted frosted back flashcard
    let backCardRect = CGRect(x: s * 0.26, y: s * 0.30, width: s * 0.48, height: s * 0.44)
    ctx.saveGState()
    ctx.translateBy(x: s * 0.50, y: s * 0.50)
    ctx.rotate(by: 0.14) // ~8 deg CCW matching Android -8 deg rotation
    ctx.translateBy(x: -s * 0.50, y: -s * 0.50)
    let backPath = CGPath(roundedRect: backCardRect, cornerWidth: s * 0.07, cornerHeight: s * 0.07, transform: nil)
    ctx.addPath(backPath)
    ctx.setFillColor(rgba(1, 1, 1, 0.28))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp white front flashcard with soft drop shadow
    let frontCardRect = CGRect(x: s * 0.25, y: s * 0.26, width: s * 0.50, height: s * 0.46)
    let frontPath = CGPath(roundedRect: frontCardRect, cornerWidth: s * 0.075, cornerHeight: s * 0.075, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: s * 0.008, height: -s * 0.018), blur: s * 0.036, color: rgba(0, 0, 0, 0.24))
    ctx.addPath(frontPath)
    ctx.setFillColor(rgba(1, 1, 1, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Top-right azure pronunciation accent dot (#0A84FF)
    let dotSize = s * 0.068
    let dotRect = CGRect(x: s * 0.625, y: s * 0.59, width: dotSize, height: dotSize)
    ctx.addEllipse(in: dotRect)
    ctx.setFillColor(rgba(0.039, 0.518, 1.000))
    ctx.fillPath()

    // Primary sapphire word pill (#1D4ED8)
    let line1 = CGRect(x: s * 0.325, y: s * 0.525, width: s * 0.26, height: s * 0.056)
    ctx.addPath(CGPath(roundedRect: line1, cornerWidth: s * 0.028, cornerHeight: s * 0.028, transform: nil))
    ctx.setFillColor(rgba(0.114, 0.306, 0.847))
    ctx.fillPath()

    // Secondary sky-blue line pill (#60A5FA)
    let line2 = CGRect(x: s * 0.325, y: s * 0.43, width: s * 0.345, height: s * 0.046)
    ctx.addPath(CGPath(roundedRect: line2, cornerWidth: s * 0.023, cornerHeight: s * 0.023, transform: nil))
    ctx.setFillColor(rgba(0.376, 0.647, 0.980))
    ctx.fillPath()

    // Bottom warm gold translation pill (#F59E0B)
    let line3 = CGRect(x: s * 0.325, y: s * 0.34, width: s * 0.195, height: s * 0.046)
    ctx.addPath(CGPath(roundedRect: line3, cornerWidth: s * 0.023, cornerHeight: s * 0.023, transform: nil))
    ctx.setFillColor(rgba(0.961, 0.620, 0.043))
    ctx.fillPath()

    // Subtle white specular inner border around squircle
    let strokeInset = s * 0.0075
    let innerBorderRect = iconRect.insetBy(dx: strokeInset, dy: strokeInset)
    let innerBorderPath = CGPath(roundedRect: innerBorderRect, cornerWidth: cornerRadius - strokeInset, cornerHeight: cornerRadius - strokeInset, transform: nil)
    ctx.addPath(innerBorderPath)
    ctx.setStrokeColor(rgba(1, 1, 1, 0.22))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()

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

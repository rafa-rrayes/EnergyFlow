#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
    let size = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let scale = size / 1024.0
    cg.scaleBy(x: scale, y: scale)

    // 1. macOS squircle body (824x824 centered in 1024x1024)
    let inset: CGFloat = 100.0
    let bodyRect = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let cornerRadius: CGFloat = 186.0
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft ambient shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))
    cg.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0))
    cg.addPath(bodyPath)
    cg.fillPath()
    cg.restoreGState()

    // Clip to squircle for internal fills
    cg.saveGState()
    cg.addPath(bodyPath)
    cg.clip()

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    // Dark obsidian gradient background
    let bgColors = [
        CGColor(red: 0.14, green: 0.17, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.07, green: 0.09, blue: 0.12, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: 512, y: 924),
            end: CGPoint(x: 512, y: 100),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Subtle emerald glow on left & amber glow on right
    let leftGlowColors = [
        CGColor(red: 0.18, green: 0.85, blue: 0.45, alpha: 0.28),
        CGColor(red: 0.18, green: 0.85, blue: 0.45, alpha: 0.0)
    ] as CFArray
    if let leftGlow = CGGradient(colorsSpace: colorSpace, colors: leftGlowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            leftGlow,
            startCenter: CGPoint(x: 340, y: 530),
            startRadius: 20,
            endCenter: CGPoint(x: 340, y: 530),
            endRadius: 420,
            options: []
        )
    }

    let rightGlowColors = [
        CGColor(red: 1.0, green: 0.60, blue: 0.18, alpha: 0.22),
        CGColor(red: 1.0, green: 0.60, blue: 0.18, alpha: 0.0)
    ] as CFArray
    if let rightGlow = CGGradient(colorsSpace: colorSpace, colors: rightGlowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            rightGlow,
            startCenter: CGPoint(x: 700, y: 490),
            startRadius: 20,
            endCenter: CGPoint(x: 700, y: 490),
            endRadius: 380,
            options: []
        )
    }

    // 2. Energy flow track running behind the central badge (left green -> right amber)
    let trackPath = CGMutablePath()
    trackPath.move(to: CGPoint(x: 185, y: 512))
    trackPath.addLine(to: CGPoint(x: 839, y: 512))

    cg.saveGState()
    cg.addPath(trackPath)
    cg.setLineWidth(26)
    cg.setLineCap(.round)
    cg.replacePathWithStrokedPath()
    cg.clip()
    let flowColors = [
        CGColor(red: 0.20, green: 0.88, blue: 0.48, alpha: 0.85),
        CGColor(red: 0.26, green: 0.90, blue: 0.52, alpha: 0.95),
        CGColor(red: 1.0, green: 0.62, blue: 0.18, alpha: 0.92)
    ] as CFArray
    if let flowGrad = CGGradient(colorsSpace: colorSpace, colors: flowColors, locations: [0.0, 0.5, 1.0]) {
        cg.drawLinearGradient(
            flowGrad,
            start: CGPoint(x: 185, y: 512),
            end: CGPoint(x: 839, y: 512),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    cg.restoreGState()

    // Glowing flow particles on left and right tracks
    func drawParticle(center: CGPoint, color: CGColor) {
        let glowRect = CGRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72)
        cg.setFillColor(color.copy(alpha: 0.30)!)
        cg.fillEllipse(in: glowRect)
        let coreRect = CGRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38)
        cg.setFillColor(color)
        cg.fillEllipse(in: coreRect)
    }
    drawParticle(center: CGPoint(x: 248, y: 512), color: CGColor(red: 0.30, green: 0.95, blue: 0.55, alpha: 1.0))
    drawParticle(center: CGPoint(x: 776, y: 512), color: CGColor(red: 1.0, green: 0.70, blue: 0.24, alpha: 1.0))

    // 3. Central frosted energy hub circle
    let ringCenter = CGPoint(x: 512, y: 512)
    let outerRadius: CGFloat = 215
    let ringRect = CGRect(
        x: ringCenter.x - outerRadius,
        y: ringCenter.y - outerRadius,
        width: outerRadius * 2,
        height: outerRadius * 2
    )

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
    cg.setFillColor(CGColor(red: 0.11, green: 0.15, blue: 0.19, alpha: 0.96))
    cg.fillEllipse(in: ringRect)
    cg.restoreGState()

    // Bright gradient ring border
    cg.saveGState()
    cg.addEllipse(in: ringRect.insetBy(dx: 7, dy: 7))
    cg.setLineWidth(14)
    cg.replacePathWithStrokedPath()
    cg.clip()
    if let ringGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.28, green: 0.94, blue: 0.56, alpha: 0.95),
            CGColor(red: 1.0, green: 0.68, blue: 0.22, alpha: 0.90)
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            ringGrad,
            start: CGPoint(x: ringRect.minX, y: ringRect.maxY),
            end: CGPoint(x: ringRect.maxX, y: ringRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    cg.restoreGState()

    // 4. Crisp central lightning bolt
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: 544, y: 676))
    bolt.addLine(to: CGPoint(x: 416, y: 496))
    bolt.addLine(to: CGPoint(x: 506, y: 496))
    bolt.addLine(to: CGPoint(x: 476, y: 348))
    bolt.addLine(to: CGPoint(x: 608, y: 528))
    bolt.addLine(to: CGPoint(x: 518, y: 528))
    bolt.closeSubpath()

    cg.saveGState()
    cg.setShadow(offset: .zero, blur: 26, color: CGColor(red: 0.26, green: 0.96, blue: 0.56, alpha: 0.65))
    cg.addPath(bolt)
    cg.clip()
    if let boltGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.55, green: 1.0, blue: 0.72, alpha: 1.0),
            CGColor(red: 0.18, green: 0.86, blue: 0.46, alpha: 1.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        cg.drawLinearGradient(
            boltGrad,
            start: CGPoint(x: 512, y: 680),
            end: CGPoint(x: 512, y: 348),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    cg.restoreGState()

    // 5. Subtle inner specular border on squircle
    cg.restoreGState()
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    cg.setLineWidth(4.0)
    cg.addPath(bodyPath)
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

// Standard PNG-backed Apple ICNS chunks (macOS 10.7+)
let icnsChunks: [(String, Int)] = [
    ("icp4", 16),   // 16x16
    ("ic11", 32),   // 16x16@2x
    ("icp5", 32),   // 32x32
    ("ic12", 64),   // 32x32@2x
    ("ic07", 128),  // 128x128
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),  // 256x256
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),  // 512x512
    ("ic10", 1024)  // 512x512@2x
]

var pngCache: [Int: Data] = [:]
var body = Data()

for (chunkType, px) in icnsChunks {
    let pngData: Data
    if let cached = pngCache[px] {
        pngData = cached
    } else {
        let rep = renderIcon(pixelSize: px)
        guard let encoded = rep.representation(using: .png, properties: [:]) else {
            fputs("Failed to encode \(px)x\(px) PNG\n", stderr)
            exit(1)
        }
        pngCache[px] = encoded
        pngData = encoded
    }

    body.append(contentsOf: chunkType.utf8.prefix(4))
    appendUInt32BE(&body, UInt32(8 + pngData.count))
    body.append(pngData)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: outputURL)

#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Could not create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS icon safe inset (~10% padding around squircle)
    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let rounded = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.018), blur: size * 0.04, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(rounded)
    ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Anodized graphite gradient inside squircle
    ctx.saveGState()
    ctx.addPath(rounded)
    ctx.clip()

    let colors = [
        CGColor(srgbRed: 0.165, green: 0.168, blue: 0.185, alpha: 1),
        CGColor(srgbRed: 0.082, green: 0.084, blue: 0.092, alpha: 1),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle machined specular rim (exact concentric corner radius)
    if px >= 32 {
        let rimInset = max(1.0, size * 0.004)
        let innerRect = rect.insetBy(dx: rimInset, dy: rimInset)
        let innerRadius = max(0, cornerRadius - rimInset)
        let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)
        ctx.addPath(innerPath)
        ctx.setStrokeColor(CGColor(gray: 1.0, alpha: 0.14))
        ctx.setLineWidth(max(1.0, size * 0.006))
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Luminous geometric ᚱ Rune mark (mathematically exact junction, optically centered)
    let g = rect.insetBy(dx: rect.width * 0.29, dy: rect.height * 0.22)
    let strokeW = max(1.5, rect.width * 0.064)
    let path = CGMutablePath()
    // CoreGraphics origin is bottom-left
    let stemX = g.minX + g.width * 0.15
    let apexX = g.maxX - g.width * 0.04
    let apexY = g.minY + g.height * 0.56
    let waistY = g.minY + g.height * 0.34

    // Vertical stem
    path.move(to: CGPoint(x: stemX, y: g.maxY))
    path.addLine(to: CGPoint(x: stemX, y: g.minY))

    // Upper chevron
    path.move(to: CGPoint(x: stemX, y: g.maxY - g.height * 0.03))
    path.addLine(to: CGPoint(x: apexX, y: apexY))
    path.addLine(to: CGPoint(x: stemX, y: waistY))

    // Leg emerging seamlessly from t = 0.46 along the lower chevron edge
    let t: CGFloat = 0.46
    let legStartX = stemX + t * (apexX - stemX)
    let legStartY = waistY + t * (apexY - waistY)
    path.move(to: CGPoint(x: legStartX, y: legStartY))
    path.addLine(to: CGPoint(x: g.maxX, y: g.minY))

    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(strokeW)
    ctx.setStrokeColor(CGColor(srgbRed: 0.965, green: 0.965, blue: 0.975, alpha: 1))
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.008), blur: size * 0.025, color: CGColor(gray: 0, alpha: 0.4))
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { fatalError("makeImage failed") }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG failed") }
    return png
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in specs {
    let data = renderIcon(px: px)
    try data.write(to: outDir.appendingPathComponent(filename))
}

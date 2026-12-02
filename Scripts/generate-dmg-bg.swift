#!/usr/bin/env swift
// Renders a Retina-ready (1x + 2x) DMG installer background in Rune's
// native Snow/Paper + grainy lichen botanical design language.
//
// Usage:
//   swift Scripts/generate-dmg-bg.swift <output-dir> [version]
// Produces:
//   <output-dir>/background@1x.png (660x400)
//   <output-dir>/background@2x.png (1320x800)

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-dmg-bg.swift <output-dir> [version]\n", stderr)
    exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let version = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : "1.0.0"
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Logical window content dimensions (points)
let W: CGFloat = 660
let H: CGFloat = 400

// Card and cue centers in top-left Finder coordinate space (points).
// Icons sit at (186, 198) and (474, 198); cards frame both icon + label symmetrically.
// Must stay in exact sync with Scripts/create-dmg.sh.
let leftCardCenter = CGPoint(x: 186, y: 213)
let rightCardCenter = CGPoint(x: 474, y: 213)
let arrowCenter = CGPoint(x: 330, y: 200)

struct RGB {
    var r: Double
    var g: Double
    var b: Double

    init(_ hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    static func lerp(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        RGB(
            r: a.r + (b.r - a.r) * t,
            g: a.g + (b.g - a.g) * t,
            b: a.b + (b.b - a.b) * t
        )
    }
}

func smoothstep(_ t: Double) -> Double {
    let x = max(0.0, min(1.0, t))
    return x * x * (3.0 - 2.0 * x)
}

/// Evaluates a smooth 3x3 mesh gradient faithful to `RuneArtwork.swift`:
/// warm linen-sage mist at the top flowing through botanical sage into deep lichen pine.
func sampleLichenMesh(u: Double, v: Double) -> RGB {
    // Exact RuneArtwork palette, tuned subtly so top editorial ink reads cleanly
    // and the lower icon label zone holds balanced contrast across Light & Dark macOS appearances.
    let grid: [[RGB]] = [
        [RGB(0xEAE8DC), RGB(0xD8DCC8), RGB(0xB4C2A6)],
        [RGB(0xCED4BA), RGB(0x9CB08F), RGB(0x6D8B6E)],
        [RGB(0x839A7A), RGB(0x55775C), RGB(0x2F5242)],
    ]

    // Subtle organic warp matching RuneArtwork's off-center interior control point (0.42, 0.58)
    let wu = max(0.0, min(1.0, u + 0.055 * sin(v * .pi) * (0.5 - u)))
    let wv = max(0.0, min(1.0, v + 0.060 * sin(u * .pi) * (v - 0.35)))

    let gx = wu * 2.0
    let gy = wv * 2.0
    let ix = min(1, max(0, Int(floor(gx))))
    let iy = min(1, max(0, Int(floor(gy))))
    let tx = smoothstep(gx - Double(ix))
    let ty = smoothstep(gy - Double(iy))

    let top = RGB.lerp(grid[iy][ix], grid[iy][ix + 1], tx)
    let bot = RGB.lerp(grid[iy + 1][ix], grid[iy + 1][ix + 1], tx)
    return RGB.lerp(top, bot, ty)
}

func makeLichenBaseImage(pxW: Int, pxH: Int, scale: Int) -> CGImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 255, count: pxW * pxH * 4)

    // Precompute tileable 128x128 grain (matching RuneArtwork's exact seed & density)
    let tile = 128
    var grainShade = [Double](repeating: 0, count: tile * tile)
    var grainAlpha = [Double](repeating: 0, count: tile * tile)
    var seed: UInt64 = 0x52554E45
    func nextRand() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 40) / Double(1 << 24)
    }
    for i in 0..<(tile * tile) {
        if nextRand() < 0.145 {
            grainShade[i] = nextRand() > 0.5 ? 1.0 : 0.0
            grainAlpha[i] = nextRand() * 0.125
        }
    }

    for y in 0..<pxH {
        let v = Double(y) / Double(max(1, pxH - 1))
        let gy = (scale == 1 ? (y * 2) : y) % tile
        for x in 0..<pxW {
            let u = Double(x) / Double(max(1, pxW - 1))
            let gx = (scale == 1 ? (x * 2) : x) % tile
            let gi = gy * tile + gx

            var c = sampleLichenMesh(u: u, v: v)

            // Soft vignette warmth & top-left sunlight bloom
            let dxTop = (u - 0.16) * 1.1
            let dyTop = (v - 0.08) * 1.4
            let bloom = max(0.0, 1.0 - sqrt(dxTop * dxTop + dyTop * dyTop))
            let lift = bloom * bloom * 0.075
            c.r = min(1.0, c.r + lift)
            c.g = min(1.0, c.g + lift * 0.96)
            c.b = min(1.0, c.b + lift * 0.85)

            // Blend fine tactile grain
            let ga = grainAlpha[gi]
            if ga > 0 {
                let gs = grainShade[gi]
                c.r = c.r * (1.0 - ga) + gs * ga
                c.g = c.g * (1.0 - ga) + gs * ga
                c.b = c.b * (1.0 - ga) + gs * ga
            }

            let idx = (y * pxW + x) * 4
            pixels[idx]     = UInt8(max(0, min(255, Int(c.r * 255.0 + 0.5))))
            pixels[idx + 1] = UInt8(max(0, min(255, Int(c.g * 255.0 + 0.5))))
            pixels[idx + 2] = UInt8(max(0, min(255, Int(c.b * 255.0 + 0.5))))
            pixels[idx + 3] = 255
        }
    }

    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: pxW * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    )!
}

/// Draws Rune's geometric ᚱ mark inside `rect` in top-left (flipped) coordinates.
func drawRuneMark(in ctx: CGContext, rect: CGRect, color: CGColor, lineWidth: CGFloat) {
    let path = CGMutablePath()
    let stemX = rect.minX + rect.width * 0.16
    let apexX = rect.maxX - rect.width * 0.04
    let apexY = rect.minY + rect.height * 0.44
    let waistY = rect.minY + rect.height * 0.66

    // Vertical stem
    path.move(to: CGPoint(x: stemX, y: rect.minY))
    path.addLine(to: CGPoint(x: stemX, y: rect.maxY))

    // Upper chevron
    path.move(to: CGPoint(x: stemX, y: rect.minY + rect.height * 0.03))
    path.addLine(to: CGPoint(x: apexX, y: apexY))
    path.addLine(to: CGPoint(x: stemX, y: waistY))

    // Leg emerging seamlessly from t = 0.46 along the lower chevron edge
    let t: CGFloat = 0.46
    let legStartX = stemX + t * (apexX - stemX)
    let legStartY = waistY + t * (apexY - waistY)
    path.move(to: CGPoint(x: legStartX, y: legStartY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))

    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(lineWidth)
    ctx.setStrokeColor(color)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

func drawSlotWell(in ctx: CGContext, center: CGPoint, isDropTarget: Bool) {
    let width: CGFloat = 164
    let height: CGFloat = 178
    let radius: CGFloat = 28
    let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()

    if isDropTarget {
        // Subtle recessed drop zone for Applications (balanced contrast for label + blue folder)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.985, green: 0.985, blue: 0.965, alpha: 0.21))
        ctx.fillPath()

        // Crisp dashed rounded outline
        let insetRect = rect.insetBy(dx: 1.0, dy: 1.0)
        let dashPath = CGPath(roundedRect: insetRect, cornerWidth: radius - 1, cornerHeight: radius - 1, transform: nil)
        ctx.addPath(dashPath)
        ctx.setStrokeColor(CGColor(srgbRed: 0.97, green: 0.98, blue: 0.95, alpha: 0.58))
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [6.5, 5.5])
        ctx.setLineCap(.round)
        ctx.strokePath()
    } else {
        // Soft elevated translucent sage-paper plinth for Rune.app
        ctx.setShadow(
            offset: CGSize(width: 0, height: 8),
            blur: 22,
            color: CGColor(srgbRed: 0.10, green: 0.20, blue: 0.15, alpha: 0.15)
        )
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.985, green: 0.980, blue: 0.955, alpha: 0.31))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        // Crisp luminous hairline border
        let borderRect = rect.insetBy(dx: 0.5, dy: 0.5)
        let borderPath = CGPath(roundedRect: borderRect, cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil)
        ctx.addPath(borderPath)
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.48))
        ctx.setLineWidth(1.0)
        ctx.strokePath()
    }

    ctx.restoreGState()
}

func drawDirectionalCue(in ctx: CGContext, center: CGPoint) {
    ctx.saveGState()

    // Subtle frosted circular medallion housing a refined arrow
    let diameter: CGFloat = 46
    let circleRect = CGRect(
        x: center.x - diameter / 2,
        y: center.y - diameter / 2,
        width: diameter,
        height: diameter
    )
    let circlePath = CGPath(ellipseIn: circleRect, transform: nil)

    // Soft elevation shadow
    ctx.setShadow(
        offset: CGSize(width: 0, height: 4),
        blur: 14,
        color: CGColor(srgbRed: 0.10, green: 0.20, blue: 0.15, alpha: 0.16)
    )
    ctx.addPath(circlePath)
    ctx.setFillColor(CGColor(srgbRed: 0.985, green: 0.978, blue: 0.945, alpha: 0.88))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // Hairline rim
    ctx.addPath(CGPath(ellipseIn: circleRect.insetBy(dx: 0.5, dy: 0.5), transform: nil))
    ctx.setStrokeColor(CGColor(srgbRed: 0.10, green: 0.12, blue: 0.10, alpha: 0.08))
    ctx.setLineWidth(1.0)
    ctx.strokePath()

    // Crisp dark-ink directional arrow centered inside medallion
    let arrow = CGMutablePath()
    let leftX = center.x - 8.5
    let rightX = center.x + 8.5
    arrow.move(to: CGPoint(x: leftX, y: center.y))
    arrow.addLine(to: CGPoint(x: rightX, y: center.y))
    arrow.move(to: CGPoint(x: rightX - 5.5, y: center.y - 5.5))
    arrow.addLine(to: CGPoint(x: rightX, y: center.y))
    arrow.addLine(to: CGPoint(x: rightX - 5.5, y: center.y + 5.5))

    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(1.85)
    ctx.setStrokeColor(CGColor(srgbRed: 0.102, green: 0.102, blue: 0.094, alpha: 0.88))
    ctx.addPath(arrow)
    ctx.strokePath()

    // Quiet trailing motion dots on either side connecting the two wells
    let dotOffsets: [CGFloat] = [-40, -32, 32, 40]
    let dotAlphas: [CGFloat]  = [0.22, 0.36, 0.36, 0.22]
    for (dx, alpha) in zip(dotOffsets, dotAlphas) {
        let r: CGFloat = 1.75
        let dotRect = CGRect(x: center.x + dx - r, y: center.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor(CGColor(srgbRed: 0.985, green: 0.978, blue: 0.945, alpha: alpha))
        ctx.fillEllipse(in: dotRect)
    }

    ctx.restoreGState()
}

func renderBackground(scale: Int) -> Data {
    let pxW = Int(W) * scale
    let pxH = Int(H) * scale
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    guard let ctx = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Could not create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)
    ctx.setAllowsFontSubpixelPositioning(true)
    ctx.setShouldSubpixelPositionFonts(true)

    // 1. Paint full-bleed grainy lichen mesh gradient (unflipped pixel space)
    let baseImg = makeLichenBaseImage(pxW: pxW, pxH: pxH, scale: scale)
    ctx.draw(baseImg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))

    // Switch to flipped top-left logical coordinates (660 x 400 points)
    ctx.saveGState()
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.translateBy(x: 0, y: H)
    ctx.scaleBy(x: 1, y: -1)

    // 2. Subtle top-light paper sheen hairline at very top edge
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: 1))

    // 3. Draw frosted placement wells & central directional medallion
    drawSlotWell(in: ctx, center: leftCardCenter, isDropTarget: false)
    drawSlotWell(in: ctx, center: rightCardCenter, isDropTarget: true)
    drawDirectionalCue(in: ctx, center: arrowCenter)

    // 4. Subtle quiet rule above footer
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.15))
    ctx.fill(CGRect(x: 190, y: 350, width: W - 380, height: 1))

    // 5. Typography using AppKit (New York serif + SF Pro + SF Mono)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let baseSerif = NSFont.systemFont(ofSize: 28, weight: .regular)
    let displayFont: NSFont
    if let desc = baseSerif.fontDescriptor.withDesign(.serif),
       let f = NSFont(descriptor: desc, size: 28) {
        displayFont = f
    } else {
        displayFont = NSFont(name: "Georgia", size: 28) ?? baseSerif
    }

    let subtitleFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)
    let footerFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)

    let inkPrimary = NSColor(srgbRed: 0.105, green: 0.125, blue: 0.105, alpha: 0.94)
    let inkMuted   = NSColor(srgbRed: 0.155, green: 0.205, blue: 0.165, alpha: 0.80)
    let inkFooter  = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.94, alpha: 0.75)

    // Title lockup: subtle ᚱ mark + "Rune" in New York serif, optically aligned to cap height
    let titleStr = NSAttributedString(
        string: "Rune",
        attributes: [
            .font: displayFont,
            .foregroundColor: inkPrimary,
            .kern: -0.45 as NSNumber,
        ]
    )
    let titleSize = titleStr.size()
    let markW: CGFloat = 12.8
    let markH: CGFloat = 18.0
    let markGap: CGFloat = 8.5
    let lockupW = markW + markGap + titleSize.width
    let lockupX = (W - lockupW) / 2.0
    let titleY: CGFloat = 28

    let markRect = CGRect(
        x: lockupX,
        y: titleY + (titleSize.height - markH) / 2.0 + 1.2,
        width: markW,
        height: markH
    )
    drawRuneMark(
        in: ctx,
        rect: markRect,
        color: CGColor(srgbRed: 0.105, green: 0.125, blue: 0.105, alpha: 0.90),
        lineWidth: 1.85
    )
    titleStr.draw(at: CGPoint(x: lockupX + markW + markGap, y: titleY))

    // Subtitle instruction
    let subStr = NSAttributedString(
        string: "Drag Rune into Applications to install",
        attributes: [
            .font: subtitleFont,
            .foregroundColor: inkMuted,
            .kern: -0.1 as NSNumber,
        ]
    )
    let subSize = subStr.size()
    subStr.draw(at: CGPoint(x: (W - subSize.width) / 2.0, y: 66))

    // Quiet footer metadata
    let footStr = NSAttributedString(
        string: "v\(version)  ·  macOS 15+  ·  Apple Silicon",
        attributes: [
            .font: footerFont,
            .foregroundColor: inkFooter,
            .kern: 0.3 as NSNumber,
        ]
    )
    let footSize = footStr.size()
    footStr.draw(at: CGPoint(x: (W - footSize.width) / 2.0, y: 364))

    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { fatalError("makeImage failed") }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: W, height: H)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed")
    }
    return png
}

try renderBackground(scale: 1).write(to: outDir.appendingPathComponent("background@1x.png"))
try renderBackground(scale: 2).write(to: outDir.appendingPathComponent("background@2x.png"))

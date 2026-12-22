// Draws the three app icon proposals (white bolt on Xcode-like blue) into docs/icons.
// Usage: swift scripts/icon-proposals.swift [output folder]
import AppKit
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/icons"
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

/// Drawing helpers on a 1024 canvas with y growing downwards. Shadows ignore the transform, hence `scale`.
struct Pen {
    let g: CGContext
    var scale: CGFloat { CGFloat(g.width) / 1024 }

    func clipped(_ path: CGPath, _ body: () -> Void) {
        g.saveGState(); g.addPath(path); g.clip(); body(); g.restoreGState()
    }
    func fill(_ path: CGPath, _ color: CGColor) { g.addPath(path); g.setFillColor(color); g.fillPath() }
    func linear(_ path: CGPath, _ stops: [(CGFloat, CGColor)], from a: CGPoint, to b: CGPoint) {
        clipped(path) {
            g.drawLinearGradient(gradient(stops), start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
    func vertical(_ path: CGPath, _ stops: [(CGFloat, CGColor)]) {
        let r = path.boundingBoxOfPath
        linear(path, stops, from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
    }
    func radial(_ path: CGPath, _ stops: [(CGFloat, CGColor)], at c: CGPoint, radius: CGFloat) {
        clipped(path) {
            g.drawRadialGradient(gradient(stops), startCenter: c, startRadius: 0, endCenter: c, endRadius: radius, options: [])
        }
    }
    func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }
    func shadowed(dx: CGFloat = 0, dy: CGFloat, blur: CGFloat, _ color: CGColor, _ body: () -> Void) {
        g.saveGState()
        g.setShadow(offset: CGSize(width: dx * scale, height: -dy * scale), blur: blur * scale, color: color)
        body()
        g.restoreGState()
    }
    /// Shading along the inside edge of a shape.
    func inner(_ path: CGPath, dy: CGFloat, blur: CGFloat, _ color: CGColor) {
        clipped(path) {
            shadowed(dy: dy, blur: blur, color) {
                g.addRect(CGRect(x: -500, y: -500, width: 2024, height: 2024)); g.addPath(path)
                g.setFillColor(rgb(0)); g.fillPath(using: .evenOdd)
            }
        }
    }
}

func tile(_ inset: CGFloat = 0) -> CGPath {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824).insetBy(dx: inset, dy: inset)
    return RoundedRectangle(cornerRadius: 186 - inset, style: .continuous).path(in: r).cgPath
}

func bolt(rounding r: CGFloat, size: CGFloat = 1) -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: [(604, 206), (322, 556), (482, 556), (420, 818), (702, 468), (542, 468)].map { CGPoint(x: $0.0, y: $0.1) })
    p.closeSubpath()
    let round = p.union(p.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 10))
    var t = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: size, y: size).translatedBy(x: -512, y: -512)
    return round.copy(using: &t)!
}

let xcodeBlue: [(CGFloat, CGColor)] = [(0, rgb(0x01A4FF)), (0.5, rgb(0x148AFB)), (1, rgb(0x2668F8))]

/// 1. Classic: silver frame, glossy glass, a raised enamel bolt.
func classic(_ p: Pen) {
    p.shadowed(dy: 16, blur: 34, rgb(0x000000, 0.45)) { p.fill(tile(), rgb(0xB9C2CF)) }
    p.vertical(tile(), [(0, rgb(0xFFFFFF)), (0.45, rgb(0xC9D1DC)), (0.55, rgb(0xAEB8C6)), (1, rgb(0xE9EEF5))])
    p.inner(tile(), dy: -4, blur: 6, rgb(0x5B6678, 0.7))
    let glass = tile(34)
    p.vertical(glass, [(0, rgb(0x0592F2)), (0.55, rgb(0x0F6CE0)), (1, rgb(0x123FB4))])
    p.radial(glass, [(0, rgb(0x5FD0FF, 0.95)), (1, rgb(0x5FD0FF, 0))], at: CGPoint(x: 512, y: 900), radius: 520)
    p.inner(glass, dy: 10, blur: 26, rgb(0x001A52, 0.85))

    let b = bolt(rounding: 24, size: 0.98)
    p.shadowed(dy: 24, blur: 34, rgb(0x00143F, 0.75)) { p.fill(b, rgb(0xFFFFFF)) }
    p.vertical(b, [(0, rgb(0xFFFFFF)), (0.5, rgb(0xF1F6FC)), (1, rgb(0xBFD0E6))])
    p.inner(b, dy: -9, blur: 12, rgb(0x4B6C9C, 0.75))
    p.inner(b, dy: 7, blur: 5, rgb(0xFFFFFF))

    // Reflection over everything
    p.clipped(tile(42)) {
        let gloss = CGPath(ellipseIn: CGRect(x: -160, y: -420, width: 1344, height: 900), transform: nil)
        p.linear(gloss, [(0, rgb(0xFFFFFF, 0.62)), (1, rgb(0xFFFFFF, 0.08))], from: CGPoint(x: 0, y: 140), to: CGPoint(x: 0, y: 480))
    }
}

/// 2. Flat: Xcode's blue, a plain white bolt, a hairline of light on the edge.
func flat(_ p: Pen) {
    p.shadowed(dy: 10, blur: 20, rgb(0x000000, 0.25)) { p.fill(tile(), rgb(0x148AFB)) }
    p.vertical(tile(), xcodeBlue)
    p.clipped(tile()) {
        p.g.addPath(tile()); p.g.setLineWidth(8); p.g.setStrokeColor(rgb(0x7FDBFF, 0.55)); p.g.strokePath()
    }
    p.fill(bolt(rounding: 34, size: 0.88), rgb(0xFFFFFF))
}

/// 3. Futuristic: electric night blue, a glowing bolt cut into slices that leave trails of light.
func futuristic(_ p: Pen) {
    p.shadowed(dy: 12, blur: 26, rgb(0x000A3C, 0.5)) { p.fill(tile(), rgb(0x0A2BD8)) }
    p.linear(tile(), [(0, rgb(0x00B2FF)), (0.42, rgb(0x0B5CFF)), (1, rgb(0x0A0F6B))],
             from: CGPoint(x: 820, y: 100), to: CGPoint(x: 220, y: 924))
    p.radial(tile(), [(0, rgb(0x43E0FF, 0.8)), (0.5, rgb(0x1E8BFF, 0.35)), (1, rgb(0x1E8BFF, 0))],
             at: CGPoint(x: 560, y: 500), radius: 440)

    var lean = CGAffineTransform(a: 1, b: 0, c: -0.1, d: 1, tx: 51 + 44, ty: 0)
    let shape = bolt(rounding: 6, size: 1.02).copy(using: &lean)!
    // Horizontal cuts, thinner towards the middle
    let bands: [(CGFloat, CGFloat)] = [(170, 322), (336, 436), (450, 574), (588, 688), (702, 860)]
    let slices = bands.map { band in
        shape.intersection(CGPath(rect: CGRect(x: 0, y: band.0, width: 1024, height: band.1 - band.0), transform: nil))
    }
    p.clipped(tile()) {
        let trails: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [  // y, height, length, opacity
            (262, 16, 210, 0.75), (296, 9, 330, 0.45), (372, 22, 330, 0.8), (410, 9, 250, 0.45), (486, 12, 260, 0.6),
            (530, 24, 330, 0.9), (620, 14, 330, 0.6), (656, 9, 420, 0.4), (742, 16, 330, 0.55)]
        for (y, h, length, alpha) in trails {
            let hit = shape.intersection(CGPath(rect: CGRect(x: 0, y: y, width: 1024, height: h), transform: nil)).boundingBoxOfPath
            let bar = CGPath(roundedRect: CGRect(x: hit.minX - length, y: y, width: length + 20, height: h),
                             cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
            p.linear(bar, [(0, rgb(0x6FE9FF, 0)), (1, rgb(0xD9FAFF, alpha))],
                     from: CGPoint(x: hit.minX - length, y: 0), to: CGPoint(x: hit.minX, y: 0))
        }
        for s in slices {
            p.shadowed(dy: 0, blur: 90, rgb(0x35D6FF, 0.9)) { p.fill(s, rgb(0xFFFFFF)) }
        }
        for s in slices {
            p.shadowed(dy: 0, blur: 22, rgb(0x9DF1FF)) { p.fill(s, rgb(0xFFFFFF)) }
        }
        p.g.addPath(tile()); p.g.setLineWidth(7); p.g.setStrokeColor(rgb(0x8BEBFF, 0.6)); p.g.strokePath()
    }
}

func image(_ px: Int, _ draw: (Pen) -> Void) -> CGImage {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.translateBy(x: 0, y: CGFloat(px))
    g.scaleBy(x: CGFloat(px) / 1024, y: -CGFloat(px) / 1024)
    draw(Pen(g: g))
    return g.makeImage()!
}

func save(_ image: CGImage, _ name: String) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}

let proposals: [(String, String, (Pen) -> Void)] = [
    ("1-classic", "1  Classique", classic), ("2-flat", "2  Flat", flat), ("3-futuristic", "3  Futuriste", futuristic)]
for (file, _, draw) in proposals { try save(image(1024, draw), file + ".png") }

// Comparison sheet: large, then Dock and Finder sizes, on light and dark.
let w = 1680, h = 1000
let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
g.setFillColor(rgb(0xF2F3F5)); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
g.setFillColor(rgb(0x1E1F22)); g.fill(CGRect(x: 0, y: 0, width: w, height: 190))
NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
for (i, (_, title, draw)) in proposals.enumerated() {
    let x = CGFloat(i) * 560
    g.draw(image(520, draw), in: CGRect(x: x + 20, y: 450, width: 520, height: 520))
    let text = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor(white: 0.15, alpha: 1)])
    text.draw(at: CGPoint(x: x + 280 - text.size().width / 2, y: 392))
    for y in [210, 20] as [CGFloat] {
        var left = x + 76
        for size in [128, 64, 32, 16] {
            g.draw(image(size, draw), in: CGRect(x: left, y: y + CGFloat(150 - size) / 2, width: CGFloat(size), height: CGFloat(size)))
            left += CGFloat(size) + 56
        }
    }
}
try save(g.makeImage()!, "comparison.png")

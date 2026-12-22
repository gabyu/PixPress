// Draws the PixPress app icon (original artwork: a glass bolt on blue) at every size into the asset catalog.
// Usage: swift scripts/make-icon.swift [output folder]
import AppKit
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "App/Assets.xcassets/AppIcon.appiconset"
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

/// Flat blue tile, a white glass bolt with a slim edge of light and a soft blue relief below it.
func icon(_ p: Pen, small: Bool) {
    p.shadowed(dy: 10, blur: 20, rgb(0x000000, 0.25)) { p.fill(tile(), rgb(0x148AFB)) }
    p.vertical(tile(), xcodeBlue)
    p.clipped(tile()) {
        p.g.addPath(tile()); p.g.setLineWidth(8); p.g.setStrokeColor(rgb(0x7FDBFF, 0.55)); p.g.strokePath()
    }
    let b = bolt(rounding: 34, size: small ? 0.96 : 0.88)
    guard !small else { return p.fill(b, rgb(0xFFFFFF)) }

    // Relief: the thickness of the glass, then a soft blue shade on the tile. No black.
    var down = CGAffineTransform(translationX: 0, y: 11)
    let edge = b.union(b.copy(using: &down)!)
    p.shadowed(dy: 12, blur: 30, rgb(0x0A3FC0, 0.5)) { p.fill(edge, rgb(0x8CC9FF)) }
    p.vertical(edge, [(0, rgb(0xBFE6FF)), (1, rgb(0x86BDFF))])

    // Glass: white, letting some blue through towards the bottom
    p.vertical(b, [(0, rgb(0xFFFFFF)), (0.45, rgb(0xE9F5FF)), (1, rgb(0xAFD5FF))])
    p.clipped(b) {  // a pane of light across the upper left
        let pane = CGMutablePath()
        pane.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 1024, y: 0), CGPoint(x: 1024, y: 300), CGPoint(x: 0, y: 700)])
        pane.closeSubpath()
        p.linear(pane, [(0, rgb(0xFFFFFF, 0.95)), (1, rgb(0xFFFFFF, 0.6))], from: CGPoint(x: 0, y: 240), to: CGPoint(x: 0, y: 560))
    }
    p.inner(b, dy: -5, blur: 12, rgb(0x5FAEFF, 0.55))
    p.clipped(b) { p.g.addPath(b); p.g.setLineWidth(7); p.g.setStrokeColor(rgb(0xFFFFFF, 0.95)); p.g.strokePath() }
}

func image(_ px: Int, small: Bool) -> CGImage {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.translateBy(x: 0, y: CGFloat(px))
    g.scaleBy(x: CGFloat(px) / 1024, y: -CGFloat(px) / 1024)
    icon(Pen(g: g), small: small)
    return g.makeImage()!
}

func save(_ image: CGImage, _ name: String) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}

var entries: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try save(image(size * scale, small: size <= 32), name)
        entries.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let json = try JSONSerialization.data(withJSONObject: ["images": entries, "info": ["author": "xcode", "version": 1]],
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: URL(fileURLWithPath: out).appendingPathComponent("Contents.json"))

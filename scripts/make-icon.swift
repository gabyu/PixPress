// Draws the PixPress app icon (original artwork) at every size into the asset catalog.
// Usage: swift scripts/make-icon.swift [output folder]
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "App/Assets.xcassets/AppIcon.appiconset"

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

/// A rounded card that bulges sideways, as if gently pressed from above and below.
func cushion(_ r: CGRect, corner c: CGFloat, bulge b: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + c, y: r.minY))
    p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.minY), control: CGPoint(x: r.midX, y: r.minY + b * 0.35))
    p.addCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control1: CGPoint(x: r.maxX + b, y: r.minY),
               control2: CGPoint(x: r.maxX + b, y: r.maxY))
    p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.maxY), control: CGPoint(x: r.midX, y: r.maxY - b * 0.35))
    p.addCurve(to: CGPoint(x: r.minX + c, y: r.minY), control1: CGPoint(x: r.minX - b, y: r.maxY),
               control2: CGPoint(x: r.minX - b, y: r.minY))
    p.closeSubpath()
    return p
}

func draw(_ g: CGContext, small: Bool) {
    // y grows downwards, canvas 1024
    g.translateBy(x: 0, y: 1024)
    g.scaleBy(x: 1, y: -1)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func fill(_ path: CGPath, _ colors: [CGColor], from y0: CGFloat, to y1: CGFloat) {
        g.saveGState()
        g.addPath(path); g.clip()
        g.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                             start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()
    }
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ color: CGColor, _ body: () -> Void) {
        g.saveGState()
        let s = CGFloat(g.width) / 1024  // shadows ignore the transform
        g.setShadow(offset: CGSize(width: 0, height: -dy * s), blur: blur * s, color: color)
        body()
        g.restoreGState()
    }

    // Tile
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    shadow(12, 24, rgb(0x000000, 0.35)) { g.addPath(tile); g.setFillColor(rgb(0xF4602A)); g.fillPath() }
    fill(tile, [rgb(0xFFA64D), rgb(0xF4552A)], from: 100, to: 924)

    // Card
    let card = cushion(small ? CGRect(x: 180, y: 270, width: 664, height: 500) : CGRect(x: 212, y: 314, width: 600, height: 466),
                       corner: 90, bulge: 70)
    shadow(26, 44, rgb(0x7A1E00, 0.45)) { g.addPath(card); g.setFillColor(rgb(0xFFFFFF)); g.fillPath() }
    fill(card, [rgb(0xFFFFFF), rgb(0xFBEBDD)], from: 330, to: 750)

    // Picture on the card
    let photoRect = small ? CGRect(x: 230, y: 325, width: 564, height: 390) : CGRect(x: 256, y: 360, width: 512, height: 374)
    let photo = cushion(photoRect, corner: 70, bulge: small ? 50 : 60)
    fill(photo, [rgb(0x5CC8FF), rgb(0xBDEBFF)], from: photoRect.minY, to: photoRect.maxY)
    g.saveGState()
    g.addPath(photo); g.clip()
    if !small {
        g.setFillColor(rgb(0xFFD84A)); g.fillEllipse(in: CGRect(x: 640, y: 384, width: 92, height: 92))
    }
    func hill(_ color: CGColor, _ cx: CGFloat, _ top: CGFloat, _ w: CGFloat) {
        g.setFillColor(color); g.fillEllipse(in: CGRect(x: cx - w / 2, y: top, width: w, height: w * 0.8))
    }
    let ground = photoRect.maxY
    hill(rgb(0x2FB67C), 700, ground - 96, 560)
    hill(rgb(0x4FD08F), 330, ground - 84, 620)
    g.restoreGState()

    // Face
    let ink = rgb(0x24304A), cy: CGFloat = small ? 500 : 526, spread: CGFloat = small ? 120 : 92
    let eye = small ? CGSize(width: 76, height: 100) : CGSize(width: 50, height: 66)
    for side in [-1.0, 1.0] as [CGFloat] {
        let x = 512 + side * spread
        g.setFillColor(ink)
        g.fillEllipse(in: CGRect(x: x - eye.width / 2, y: cy - eye.height / 2, width: eye.width, height: eye.height))
        if !small {
            g.setFillColor(rgb(0xFFFFFF)); g.fillEllipse(in: CGRect(x: x - 14, y: cy - 24, width: 20, height: 22))
            g.setFillColor(rgb(0xFF7E8A, 0.75)); g.fillEllipse(in: CGRect(x: x + side * 62 - 34, y: cy + 26, width: 68, height: 42))
        }
    }
    g.setStrokeColor(ink)
    g.setLineCap(.round)
    g.setLineWidth(small ? 38 : 20)
    let m: CGFloat = small ? 62 : 46, my = cy + (small ? 62 : 32)
    g.move(to: CGPoint(x: 512 - m, y: my))
    g.addQuadCurve(to: CGPoint(x: 512 + m, y: my), control: CGPoint(x: 512, y: my + (small ? 76 : 62)))
    g.strokePath()

    guard !small else { return }
    // Pixels popping off: what the file no longer carries.
    let pixels: [(CGFloat, CGFloat, CGFloat, CGFloat, Int)] = [
        (716, 222, 66, 12, 0xFFFFFF), (806, 182, 42, -10, 0xFFE27A), (818, 262, 32, 20, 0x8FE0FF), (644, 178, 32, -16, 0x8FE0FF)]
    for (x, y, size, angle, color) in pixels {
        g.saveGState()
        g.translateBy(x: x, y: y); g.rotate(by: angle * .pi / 180)
        g.addPath(CGPath(roundedRect: CGRect(x: -size / 2, y: -size / 2, width: size, height: size),
                         cornerWidth: size * 0.22, cornerHeight: size * 0.22, transform: nil))
        g.setFillColor(rgb(color)); g.fillPath()
        g.restoreGState()
    }
    // Squeeze marks above and below
    g.setStrokeColor(rgb(0xFFFFFF, 0.9)); g.setLineWidth(24)
    for (x0, x1, y, dy) in [(400.0, 624.0, 256.0, 26.0), (400.0, 624.0, 838.0, -26.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        g.move(to: CGPoint(x: x0, y: y))
        g.addQuadCurve(to: CGPoint(x: x1, y: y), control: CGPoint(x: (x0 + x1) / 2, y: y + dy))
        g.strokePath()
    }
}

func png(_ px: Int, small: Bool) -> Data {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high
    g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(g, small: small)
    return NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
}

var entries: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try png(size * scale, small: size <= 32).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
        entries.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let json = try JSONSerialization.data(withJSONObject: ["images": entries, "info": ["author": "xcode", "version": 1]],
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: URL(fileURLWithPath: out).appendingPathComponent("Contents.json"))

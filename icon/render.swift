import AppKit
import CoreGraphics

// One mark, two renderings. The geometry lives in `Mark`, so the tile and the
// menu bar glyph cannot drift apart — the only difference is colour.

func ctx(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: a)
}

enum Mark {
    static let radius: CGFloat = 0.355          // fraction of the box
    static let width: CGFloat  = 0.078          // ribbon thickness
    static let start: CGFloat  = .pi * 0.115    // gap sits squarely on the right
    static let end: CGFloat    = .pi * 1.885
    static let boltW: CGFloat  = 0.35
    static let boltH: CGFloat  = 0.45

    /// A true circle. No wobble, no overlap — just the ring and its gap.
    static func ring(_ box: CGRect) -> CGPath {
        let c = CGPoint(x: box.midX, y: box.midY)
        let r = box.width * radius
        let p = CGMutablePath()
        p.addArc(center: c, radius: r, startAngle: start, endAngle: end, clockwise: false)
        return p
    }

    static func boltBox(_ box: CGRect) -> CGRect {
        CGRect(x: box.midX - box.width * boltW / 2,
               y: box.midY - box.height * boltH / 2,
               width: box.width * boltW, height: box.height * boltH)
    }

    static func bolt(_ box: CGRect) -> CGPath {
        let b = boltBox(box)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: b.minX + b.width * x, y: b.minY + b.height * y)
        }
        let pts = [p(0.60, 1.00), p(0.18, 0.44), p(0.44, 0.44),
                   p(0.38, 0.00), p(0.82, 0.58), p(0.55, 0.58)]
        let path = CGMutablePath()
        path.move(to: pts[0])
        for q in pts.dropFirst() { path.addLine(to: q) }
        path.closeSubpath()
        return path
    }
}

func appIcon(_ size: Int) -> CGImage {
    let c = ctx(size)
    let s = CGFloat(size)
    let space = CGColorSpaceCreateDeviceRGB()

    let inset = s * 0.085
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squircle = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225,
                          cornerHeight: rect.width * 0.225, transform: nil)
    c.saveGState()
    c.addPath(squircle); c.clip()

    let bg = CGGradient(colorsSpace: space, colors: [
        rgb(62, 58, 72), rgb(20, 18, 25)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(bg, start: CGPoint(x: rect.minX, y: rect.maxY),
                         end: CGPoint(x: rect.maxX, y: rect.minY), options: [])

    // The ribbon. Shaded across its width and dropped onto the tile, so it
    // reads as a strand lying there rather than a drawn circle.
    let centre = CGPoint(x: rect.midX, y: rect.midY)
    let r = rect.width * Mark.radius
    let w = rect.width * Mark.width

    c.saveGState()
    c.setShadow(offset: CGSize(width: rect.width * 0.006, height: -rect.height * 0.012),
                blur: rect.width * 0.034, color: rgb(0, 0, 0, 0.62))
    c.setLineCap(.round)
    c.setLineWidth(w)
    c.addPath(Mark.ring(rect))
    c.replacePathWithStrokedPath()
    c.clip()
    // Pale and cool on the outside, warm and deep towards the inner edge.
    let pasta = CGGradient(colorsSpace: space, colors: [
        rgb(255, 251, 234), rgb(248, 224, 158), rgb(222, 168, 88), rgb(164, 108, 48)
    ] as CFArray, locations: [0, 0.34, 0.74, 1])!
    c.drawRadialGradient(pasta, startCenter: centre, startRadius: r + w * 0.52,
                         endCenter: centre, endRadius: r - w * 0.52,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.restoreGState()

    // A soft sheen along the upper outside, the way light sits on dried pasta.
    c.saveGState()
    c.setLineCap(.round)
    c.setLineWidth(w * 0.26)
    c.setStrokeColor(rgb(255, 253, 242, 0.68))
    let sheen = CGMutablePath()
    sheen.addArc(center: centre, radius: r + w * 0.22,
                 startAngle: .pi * 0.60, endAngle: .pi * 1.30, clockwise: false)
    c.addPath(sheen); c.strokePath()
    c.restoreGState()

    // The bolt.
    c.saveGState()
    c.addPath(Mark.bolt(rect)); c.clip()
    let bolt = CGGradient(colorsSpace: space, colors: [
        rgb(255, 206, 92), rgb(245, 152, 34)] as CFArray, locations: [0, 1])!
    let bb = Mark.boltBox(rect)
    c.drawLinearGradient(bolt, start: CGPoint(x: bb.minX, y: bb.maxY),
                         end: CGPoint(x: bb.maxX, y: bb.minY), options: [])
    c.restoreGState()

    if let glow = CGGradient(colorsSpace: space, colors: [
        rgb(255, 255, 255, 0.10), rgb(255, 255, 255, 0)] as CFArray, locations: [0, 1]) {
        let hot = CGPoint(x: rect.minX + rect.width * 0.26, y: rect.maxY - rect.height * 0.14)
        c.drawRadialGradient(glow, startCenter: hot, startRadius: 0,
                             endCenter: hot, endRadius: rect.width * 0.85, options: [])
    }
    c.addPath(squircle)
    c.setLineWidth(s * 0.008)
    c.setStrokeColor(rgb(255, 255, 255, 0.12))
    c.strokePath()
    c.restoreGState()
    return c.makeImage()!
}

func barIcon(_ size: Int) -> CGImage {
    let c = ctx(size)
    let s = CGFloat(size)
    let box = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 0.015, dy: s * 0.015)
    c.setLineCap(.round)
    c.setLineWidth(box.width * Mark.width)
    c.setStrokeColor(CGColor(gray: 0, alpha: 1))
    c.addPath(Mark.ring(box)); c.strokePath()
    c.setFillColor(CGColor(gray: 0, alpha: 1))
    c.addPath(Mark.bolt(box)); c.fillPath()
    return c.makeImage()!
}

func save(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: path))
}
for s in [16, 32, 64, 128, 256, 512, 1024] { save(appIcon(s), "icon_\(s).png") }
for s in [18, 36, 54] { save(barIcon(s), "bar_\(s).png") }
print("rendered")

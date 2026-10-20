import AppKit

// A gauge that fills to a stop short of full, with a charging bolt in the
// middle. Geometry lives in `Mark` so the tile and menu bar glyph match.

func ctx(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: a)
}
func deg(_ d: CGFloat) -> CGFloat { d * .pi / 180 }

enum Mark {
    static let radius: CGFloat = 0.30
    static let width: CGFloat = 0.085
    static let start: CGFloat = 225            // bottom left, sweeping clockwise
    static let sweep: CGFloat = 270            // gap at the bottom
    static let fill: CGFloat = 0.8             // the limit

    static func centre(_ box: CGRect) -> CGPoint { CGPoint(x: box.midX, y: box.midY - box.height * 0.01) }
    static var stopAngle: CGFloat { start - sweep * fill }

    static func arc(_ box: CGRect, to fraction: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: centre(box), radius: box.width * radius, startAngle: deg(start),
                 endAngle: deg(start - sweep * fraction), clockwise: true)
        return p
    }

    static func bolt(_ box: CGRect) -> CGPath {
        let c = centre(box), u = box.width * 0.38
        let pts: [CGPoint] = [(0.10, 0.50), (-0.24, -0.04), (-0.02, -0.04),
                              (-0.12, -0.50), (0.24, 0.08), (0.02, 0.08)]
            .map { CGPoint(x: c.x + $0.0 * u, y: c.y + $0.1 * u) }
        let p = CGMutablePath()
        p.addLines(between: pts); p.closeSubpath()
        return p
    }
}

func appIcon(_ size: Int) -> CGImage {
    let c = ctx(size), s = CGFloat(size), space = CGColorSpaceCreateDeviceRGB()
    let inset = s * 0.085
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squircle = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225,
                          cornerHeight: rect.width * 0.225, transform: nil)
    c.saveGState()
    c.addPath(squircle); c.clip()
    let bg = CGGradient(colorsSpace: space, colors: [rgb(52, 50, 46), rgb(20, 19, 18)] as CFArray,
                        locations: [0, 1])!
    c.drawLinearGradient(bg, start: CGPoint(x: rect.minX, y: rect.maxY),
                         end: CGPoint(x: rect.maxX, y: rect.minY), options: [])

    let w = rect.width * Mark.width
    c.setLineCap(.round); c.setLineWidth(w)
    // The full track, recessed.
    c.addPath(Mark.arc(rect, to: 1)); c.setStrokeColor(rgb(255, 255, 255, 0.10)); c.strokePath()

    let amber = CGGradient(colorsSpace: space, colors: [rgb(255, 214, 110), rgb(240, 140, 30)] as CFArray,
                           locations: [0, 1])!
    // The filled part, stopping at the limit.
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -rect.height * 0.01), blur: rect.width * 0.04,
                color: rgb(240, 150, 30, 0.45))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.addPath(Mark.arc(rect, to: Mark.fill)); c.replacePathWithStrokedPath()
    c.addPath(Mark.bolt(rect)); c.clip()
    c.drawLinearGradient(amber, start: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.15),
                         end: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.15), options: [])
    c.endTransparencyLayer()
    c.restoreGState()

    if let glow = CGGradient(colorsSpace: space, colors: [rgb(255, 255, 255, 0.08), rgb(255, 255, 255, 0)] as CFArray,
                             locations: [0, 1]) {
        let hot = CGPoint(x: rect.minX + rect.width * 0.26, y: rect.maxY - rect.height * 0.14)
        c.drawRadialGradient(glow, startCenter: hot, startRadius: 0, endCenter: hot,
                             endRadius: rect.width * 0.85, options: [])
    }
    c.addPath(squircle)
    c.setLineWidth(s * 0.008); c.setStrokeColor(rgb(255, 255, 255, 0.12)); c.strokePath()
    c.restoreGState()
    return c.makeImage()!
}

/// Template image: macOS tints it, so the track is just fainter ink.
func barIcon(_ size: Int) -> CGImage {
    let c = ctx(size), s = CGFloat(size)
    let box = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: -s * 0.20, dy: -s * 0.20)
    c.setLineCap(.round); c.setLineWidth(box.width * Mark.width * 0.8)
    c.addPath(Mark.arc(box, to: 1)); c.setStrokeColor(CGColor(gray: 0, alpha: 0.3)); c.strokePath()
    c.addPath(Mark.arc(box, to: Mark.fill)); c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.strokePath()
    c.setFillColor(CGColor(gray: 0, alpha: 1)); c.addPath(Mark.bolt(box)); c.fillPath()
    return c.makeImage()!
}

func save(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: path))
}
for s in [16, 32, 64, 128, 256, 512, 1024] { save(appIcon(s), "icon_\(s).png") }
for s in [18, 36, 54] { save(barIcon(s), "bar_\(s).png") }
print("rendered")

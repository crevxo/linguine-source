import AppKit

// A cursive l, one strand looped over itself, on rising waves. The tile and the
// menu bar glyph share the same strand so they can't drift apart.

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func hex(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h>>16&255)/255, green: CGFloat(h>>8&255)/255, blue: CGFloat(h&255)/255, alpha: a)
}
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func vgrad(_ c: CGContext, _ s: [UInt32], _ top: CGFloat, _ bot: CGFloat) {
    let g = CGGradient(colorsSpace: cs, colors: s.map { hex($0) } as CFArray, locations: nil)!
    c.drawLinearGradient(g, start: pt(0, top), end: pt(0, bot), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func soft(_ c: CGContext, _ k: CGFloat, _ col: CGColor, blur: CGFloat, dy: CGFloat, _ body: () -> Void) {
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: dy*k), blur: blur*k, color: col)
    c.beginTransparencyLayer(auxiliaryInfo: nil); body(); c.endTransparencyLayer(); c.restoreGState()
}

/// The strand in two parts: the rise, then the loop and tail that it crosses.
func strand() -> (over: CGPath, under: CGPath) {
    let a = CGMutablePath(), b = CGMutablePath()
    a.move(to: pt(292,322)); a.addCurve(to: pt(650,742), control1: pt(430,410), control2: pt(690,610))
    b.move(to: pt(650,742)); b.addCurve(to: pt(440,720), control1: pt(620,860), control2: pt(466,860))
    b.addCurve(to: pt(520,284), control1: pt(412,590), control2: pt(440,360))
    b.addCurve(to: pt(738,322), control1: pt(570,236), control2: pt(660,246))
    return (a, b)
}
func stroked(_ p: CGPath, _ w: CGFloat) -> CGPath {
    p.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10)
}
func waveTop(_ y: CGFloat, _ phase: CGFloat) -> CGPath {
    let m = CGMutablePath(); m.move(to: pt(0,0))
    for i in 0...100 { let x = CGFloat(i)*10.24; m.addLine(to: pt(x, y+30*sin(x/1024*2 * .pi*2+phase))) }
    m.addLine(to: pt(1024,0)); m.closeSubpath(); return m
}

func appIcon(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(px)/1024; c.scaleBy(x: k, y: k)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12*k), blur: 28*k, color: hex(0, 0.35))
    c.addPath(tile); c.setFillColor(hex(0x0E1F9C)); c.fillPath(); c.restoreGState()
    c.addPath(tile); c.clip()
    vgrad(c, [0x4A73FF, 0x2F55FF], 924, 560)
    for (i, h) in [UInt32(0x2A4BEE), 0x2140D6, 0x1833B8, 0x0E1F9C].enumerated() {
        soft(c, k, hex(0x050A30, 0.4), blur: 24, dy: 8) { c.setFillColor(hex(h)); c.addPath(waveTop(620-CGFloat(i)*120, CGFloat(i)*1.1)); c.fillPath() }
    }
    let (a, b) = strand(), w: CGFloat = 88
    c.translateBy(x: 512, y: 512); c.scaleBy(x: 0.9, y: 0.9); c.translateBy(x: -512, y: -520)
    func paint(_ p: CGPath) { c.saveGState(); c.addPath(stroked(p, w)); c.clip(); vgrad(c, [0xFFFFFF, 0xDCE6FF], 860, 240); c.restoreGState() }
    let whole = CGMutablePath(); whole.addPath(a); whole.addPath(b)
    soft(c, k, hex(0x050A30, 0.65), blur: 40, dy: -18) { paint(whole) }
    // Shadow stays on the under strand; the over strand is repainted unclipped, so no clip edge can show on it.
    c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 640)); c.addPath(stroked(b, w)); c.clip()
    c.setShadow(offset: CGSize(width: 0, height: -4*k), blur: 34*k, color: hex(0x020A3A, 0.75))
    c.addPath(stroked(a, w)); c.setFillColor(hex(0x020A3A, 0.5)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 640)); paint(a); c.restoreGState()
    return c.makeImage()!
}
/// Template image: black where ink goes, macOS tints it.
func barIcon(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px)/1024, y: CGFloat(px)/1024)
    c.translateBy(x: 512, y: 512); c.scaleBy(x: 1.1875, y: 1.1875); c.translateBy(x: -512, y: -530)
    let (a, b) = strand(); c.setFillColor(hex(0))
    c.addPath(stroked(a, 92)); c.fillPath(); c.addPath(stroked(b, 92)); c.fillPath()
    return c.makeImage()!
}
func save(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
for s in [16, 32, 64, 128, 256, 512, 1024] { save(appIcon(s), "icon_\(s).png") }
for s in [18, 36, 54] { save(barIcon(s), "bar_\(s).png") }
print("rendered")

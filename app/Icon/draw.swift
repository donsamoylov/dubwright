// Лого «Студии озвучки»: рисует варианты 1024×1024 в PNG. swift draw.swift <папка>
import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let S: CGFloat = 1024

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func grad(_ cs: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cs as CFArray, locations: locs)!
}

/// «сквиркл» macOS: скругление с плавным переходом (приближение суперэллипсом)
func squircle(_ r: CGRect, n: CGFloat = 5) -> CGPath {
    let p = CGMutablePath(); let cx = r.midX, cy = r.midY, a = r.width / 2, b = r.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath(); return p
}

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)   // сетка значков macOS

func canvas(_ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(true); ctx.interpolationQuality = .high
    draw(ctx); return ctx.makeImage()!
}

func base(_ ctx: CGContext, _ top: UInt32, _ bottom: UInt32, glow: UInt32, glowAt: CGPoint) {
    let path = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    // тень под плиткой
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: rgb(0x000000, 0.35))
    ctx.addPath(path); ctx.setFillColor(rgb(bottom)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(top), rgb(bottom)]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.drawRadialGradient(grad([rgb(glow, 0.55), rgb(glow, 0)]), startCenter: glowAt, startRadius: 0, endCenter: glowAt, endRadius: 520, options: [])
    // мягкий блик сверху
    ctx.drawLinearGradient(grad([rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
    ctx.restoreGState()
    // тонкая светлая кромка
    ctx.saveGState(); ctx.addPath(path); ctx.setStrokeColor(rgb(0xFFFFFF, 0.10)); ctx.setLineWidth(3); ctx.strokePath(); ctx.restoreGState()
}

func roundBar(_ ctx: CGContext, x: CGFloat, cy: CGFloat, w: CGFloat, h: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x - w / 2, y: cy - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil)
}

/// полоски волны, залитые градиентом слева направо
func bars(_ ctx: CGContext, heights: [CGFloat], cx: CGFloat, cy: CGFloat, w: CGFloat, gap: CGFloat, colors: [CGColor], shadow: Bool = true) {
    let total = CGFloat(heights.count) * w + CGFloat(heights.count - 1) * gap
    let p = CGMutablePath()
    for (i, h) in heights.enumerated() {
        p.addPath(roundBar(ctx, x: cx - total / 2 + w / 2 + CGFloat(i) * (w + gap), cy: cy, w: w, h: h))
    }
    if shadow {
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.30))
        ctx.addPath(p); ctx.setFillColor(rgb(0x000000, 0.01)); ctx.fillPath(); ctx.restoreGState()
    }
    ctx.saveGState(); ctx.addPath(p); ctx.clip()
    ctx.drawLinearGradient(grad(colors), start: CGPoint(x: cx - total / 2, y: cy), end: CGPoint(x: cx + total / 2, y: cy), options: [])
    ctx.restoreGState()
}

func sparkle(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ col: CGColor) {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + r * 0.12, y: c.y + r * 0.12))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + r * 0.12, y: c.y - r * 0.12))
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - r * 0.12, y: c.y - r * 0.12))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - r * 0.12, y: c.y + r * 0.12))
    ctx.saveGState(); ctx.setShadow(offset: .zero, blur: r * 0.6, color: col)
    ctx.addPath(p); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath(); ctx.restoreGState()
}

/// пузырь реплики со скругленным хвостиком снизу слева
func bubble(_ r: CGRect, radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
    let t = CGMutablePath()
    t.move(to: CGPoint(x: r.minX + r.width * 0.16, y: r.minY + 40))
    t.addCurve(to: CGPoint(x: r.minX + r.width * 0.08, y: r.minY - 62),
               control1: CGPoint(x: r.minX + r.width * 0.17, y: r.minY - 10), control2: CGPoint(x: r.minX + r.width * 0.14, y: r.minY - 40))
    t.addCurve(to: CGPoint(x: r.minX + r.width * 0.36, y: r.minY + 20),
               control1: CGPoint(x: r.minX + r.width * 0.20, y: r.minY - 52), control2: CGPoint(x: r.minX + r.width * 0.30, y: r.minY - 20))
    t.closeSubpath()
    p.addPath(t)
    return p
}

let H1: [CGFloat] = [120, 220, 330, 440, 300, 520, 380, 250, 160]          // волна
let H2: [CGFloat] = [90, 170, 260, 200, 330, 240, 150, 90]

// A: волна на ночном фоне, слева «ваш голос» (холодный), справа «персонаж» (теплый) + искра
let A = canvas { ctx in
    base(ctx, 0x2A1E6B, 0x0E0B2A, glow: 0x7C3AED, glowAt: CGPoint(x: 512, y: 560))
    bars(ctx, heights: H1, cx: 512, cy: 500, w: 52, gap: 26, colors: [rgb(0x67E8F9), rgb(0xA78BFA), rgb(0xF472B6), rgb(0xFDBA74)])
    sparkle(ctx, CGPoint(x: 760, y: 745), 58, rgb(0xFDBA74, 0.9))
    sparkle(ctx, CGPoint(x: 820, y: 655), 26, rgb(0xF472B6, 0.9))
}

// B: белый пузырь реплики, внутри волна, фон — закат (фиолетовый → коралловый)
let B = canvas { ctx in
    base(ctx, 0x8B5CF6, 0xF97362, glow: 0xFDE68A, glowAt: CGPoint(x: 300, y: 860))
    let r = CGRect(x: 205, y: 330, width: 614, height: 420)
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 36, color: rgb(0x3B0764, 0.40))
    ctx.addPath(bubble(r, radius: 150)); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath(); ctx.restoreGState()
    bars(ctx, heights: H2.map { $0 * 0.95 }, cx: 512, cy: r.midY, w: 40, gap: 24, colors: [rgb(0x7C3AED), rgb(0xDB2777), rgb(0xF97316)], shadow: false)
    sparkle(ctx, CGPoint(x: 790, y: 800), 46, rgb(0xFFFFFF, 0.9))
}

// C: два пузыря — серый «ваш» сзади, яркий «персонажа» спереди с волной
let C = canvas { ctx in
    base(ctx, 0x1F2937, 0x0B1020, glow: 0x22D3EE, glowAt: CGPoint(x: 700, y: 400))
    let back = CGRect(x: 175, y: 470, width: 430, height: 300)
    ctx.saveGState(); ctx.addPath(bubble(back, radius: 110)); ctx.setFillColor(rgb(0x94A3B8, 0.35)); ctx.fillPath(); ctx.restoreGState()
    bars(ctx, heights: [50, 100, 70, 130, 60], cx: back.midX, cy: back.midY + 6, w: 26, gap: 20, colors: [rgb(0xCBD5E1, 0.8), rgb(0xCBD5E1, 0.8)], shadow: false)
    var front = CGAffineTransform(translationX: 1024, y: 0).scaledBy(x: -1, y: 1)  // хвостик справа
    let fr = CGRect(x: 1024 - 360 - 500, y: 250, width: 500, height: 340)
    let fp = bubble(fr, radius: 130).copy(using: &front)!
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x000000, 0.45))
    ctx.addPath(fp); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(0x22D3EE), rgb(0x8B5CF6), rgb(0xEC4899)]), start: CGPoint(x: 360, y: 590), end: CGPoint(x: 860, y: 250), options: [])
    ctx.restoreGState()
    bars(ctx, heights: [70, 150, 230, 160, 260, 180, 100], cx: 1024 - fr.midX, cy: fr.midY, w: 30, gap: 20, colors: [rgb(0xFFFFFF), rgb(0xFFFFFF)], shadow: false)
}

func save(_ img: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}
save(A, "A.png"); save(B, "B.png"); save(C, "C.png")

// превью: три варианта рядом + как выглядят маленькими (64 и 32)
let W: CGFloat = 1500, Hh: CGFloat = 640
let pv = CGContext(data: nil, width: Int(W), height: Int(Hh), bitsPerComponent: 8, bytesPerRow: 0,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
pv.setFillColor(rgb(0xECECEC)); pv.fill(CGRect(x: 0, y: 0, width: W, height: Hh))
pv.interpolationQuality = .high
for (i, img) in [A, B, C].enumerated() {
    let x = 30 + CGFloat(i) * 490
    pv.draw(img, in: CGRect(x: x, y: 170, width: 440, height: 440))
    pv.draw(img, in: CGRect(x: x + 130, y: 50, width: 96, height: 96))
    pv.draw(img, in: CGRect(x: x + 250, y: 82, width: 32, height: 32))
    let label = ["A", "B", "C"][i] as NSString
    NSGraphicsContext.current = NSGraphicsContext(cgContext: pv, flipped: false)
    label.draw(at: CGPoint(x: x + 20, y: 70), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 40), .foregroundColor: NSColor.darkGray])
}
save(pv.makeImage()!, "превью.png")
print("ok")

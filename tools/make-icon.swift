// Generates Resources/AppIcon.icns: swift tools/make-icon.swift && iconutil -c icns Resources/AppIcon.iconset
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let body = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let path = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill()
    path.fill()
    ctx.restoreGState()

    ctx.saveGState()
    path.addClip()
    NSGradient(colors: [NSColor(red: 1.0, green: 0.72, blue: 0.25, alpha: 1), NSColor(red: 0.95, green: 0.40, blue: 0.20, alpha: 1)])!
        .draw(in: body, angle: -60)
    ctx.restoreGState()

    // back sheet (previous clip)
    let w = body.width
    NSColor.white.withAlphaComponent(0.45).setFill()
    NSBezierPath(roundedRect: CGRect(x: body.minX + w * 0.30, y: body.minY + w * 0.17, width: w * 0.46, height: w * 0.58),
                 xRadius: w * 0.05, yRadius: w * 0.05).fill()

    // front clipboard
    let board = CGRect(x: body.minX + w * 0.22, y: body.minY + w * 0.12, width: w * 0.48, height: w * 0.62)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: board, xRadius: w * 0.06, yRadius: w * 0.06).fill()
    // clip
    let clip = CGRect(x: board.midX - w * 0.11, y: board.maxY - w * 0.05, width: w * 0.22, height: w * 0.11)
    NSColor(red: 0.30, green: 0.30, blue: 0.36, alpha: 1).setFill()
    NSBezierPath(roundedRect: clip, xRadius: w * 0.03, yRadius: w * 0.03).fill()
    // text lines
    NSColor(red: 0.95, green: 0.40, blue: 0.20, alpha: 1).setFill()
    for (i, f) in [0.80, 0.80, 0.55].enumerated() {
        let y = board.maxY - w * 0.17 - CGFloat(i) * w * 0.11
        NSBezierPath(roundedRect: CGRect(x: board.minX + w * 0.06, y: y, width: board.width * f - w * 0.06, height: w * 0.045),
                     xRadius: w * 0.022, yRadius: w * 0.022).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = "Resources/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: dir)
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}

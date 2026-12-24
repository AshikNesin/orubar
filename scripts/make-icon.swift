// Draws the app icon and writes build/AppIcon.iconset; `make icon` turns it into
// Resources/AppIcon.icns. Keep the shapes in step with assets/icon.svg.
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)
    // macOS icon grid: an 824pt tile centred on a 1024pt canvas.
    let tile = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let u = tile.width / 64   // one unit of the 64-unit drawing in icon.svg
    func rgb(_ hex: Int) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 14.5 * u, cornerHeight: 14.5 * u, transform: nil))
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [rgb(0x2e3138), rgb(0x121316)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    ctx.restoreGState()

    // The menu bar: flipped y, so 64-unit SVG coordinates map straight across.
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: tile.minX + x * u, y: tile.maxY - y * u) }
    func dot(_ x: CGFloat, radius: CGFloat, color: CGColor) {
        let c = point(x, 32)
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: c.x - radius * u, y: c.y - radius * u, width: radius * 2 * u, height: radius * 2 * u))
    }
    let bar = CGRect(origin: point(9, 41.5), size: CGSize(width: 46 * u, height: 19 * u))
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 9.5 * u, cornerHeight: 9.5 * u, transform: nil))
    ctx.setStrokeColor(rgb(0xf5f5f7))
    ctx.setLineWidth(3.5 * u)
    ctx.strokePath()
    // Two hidden items and the one that stays.
    dot(21, radius: 2.6, color: rgb(0xf5f5f7).copy(alpha: 0.3)!)
    dot(32, radius: 2.6, color: rgb(0xf5f5f7).copy(alpha: 0.3)!)
    ctx.setShadow(offset: .zero, blur: 3 * u, color: rgb(0x30d158).copy(alpha: 0.7))
    dot(43, radius: 3.2, color: rgb(0x30d158))
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

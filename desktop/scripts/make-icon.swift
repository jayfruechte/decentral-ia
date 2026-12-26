// Draws the gold desktop icon: the iPhone app's linked neighbors on a rounded tile.
// Usage, from desktop/: swift scripts/make-icon.swift icon/icon.png
import AppKit

let size = 1024.0
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func gradient(_ stops: [(UInt32, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { color($0.0) } as CFArray, locations: stops.map(\.1))!
}
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// The Mac's tile: 824 points with room around it for the shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(shape)
ctx.setFillColor(color(0xC98F1B))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
ctx.drawLinearGradient(gradient([(0xFFE9A3, 0), (0xF2C24B, 0.38), (0xD99A1E, 0.75), (0xB87512, 1)]),
                       start: CGPoint(x: 250, y: 924), end: CGPoint(x: 770, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 5, dy: 5), cornerWidth: 180, cornerHeight: 180, transform: nil))
ctx.setStrokeColor(color(0xFFF6D6, 0.65))
ctx.setLineWidth(10)
ctx.strokePath()

// The iPhone icon's mark, centered on the tile.
func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 512 + (x - 520) * 0.84, y: 512 + (y - 515) * 0.84) }
let nodes = [place(270, 700), place(610, 780), place(790, 500), place(560, 250), place(250, 370)]
ctx.setStrokeColor(color(0x123A42))
ctx.setLineWidth(30)
ctx.setLineCap(.round)
for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 4), (4, 0), (0, 2), (1, 4), (1, 3)] {
    ctx.move(to: nodes[a])
    ctx.addLine(to: nodes[b])
    ctx.strokePath()
}
for (i, p) in nodes.enumerated() {
    let r = i == 1 ? 86.0 : 66.0
    ctx.setFillColor(color(0x123A42))
    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    if i == 1 {
        ctx.setFillColor(color(0xFFE9A3))
        ctx.fillEllipse(in: CGRect(x: p.x - 48, y: p.y - 48, width: 96, height: 96))
    }
}
ctx.restoreGState()
let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

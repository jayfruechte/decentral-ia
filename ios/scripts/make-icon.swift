// Draws the 1024×1024 app icon: a few neighbors linked directly to each other, no center.
// Usage: swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import AppKit

let size = 1024.0
func color(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(color(0x17454D))
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
let nodes = [CGPoint(x: 270, y: 700), CGPoint(x: 610, y: 780), CGPoint(x: 790, y: 500), CGPoint(x: 560, y: 250), CGPoint(x: 250, y: 370)]
ctx.setStrokeColor(color(0x7DB9BE))
ctx.setLineWidth(30)
ctx.setLineCap(.round)
for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 4), (4, 0), (0, 2), (1, 4), (1, 3)] {
    ctx.move(to: nodes[a])
    ctx.addLine(to: nodes[b])
    ctx.strokePath()
}
for (i, p) in nodes.enumerated() {
    let r = i == 1 ? 98.0 : 74.0
    ctx.setFillColor(color(i == 1 ? 0xF0A04B : 0xF6F1E9))
    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
}
let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// Draws the app icon, a shining crescent moon in a night sky, as a 1024 px PNG.
// Usage: swiftc -O scripts/app-icon.swift -o /tmp/app-icon && /tmp/app-icon icon1024.png
// then resize it into Limelight/macOS/Assets.xcassets/AppIcon.appiconset with sips.

import AppKit
import CoreGraphics

let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// macOS icon grid: 824 pt rounded square centred in 1024, with a soft drop shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0, 0, 0, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(color(0.05, 0.06, 0.16))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Night sky: deep indigo at the top to violet at the bottom.
let sky = CGGradient(colorsSpace: cs, colors: [color(0.04, 0.05, 0.17), color(0.13, 0.10, 0.36), color(0.30, 0.16, 0.48)] as CFArray,
                     locations: [0, 0.6, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

let moonCenter = CGPoint(x: 540, y: 540)
let moonRadius: CGFloat = 250

// Halo around the lit side of the moon.
let haloCenter = CGPoint(x: moonCenter.x - 70, y: moonCenter.y - 30)
let halo = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.84, 0.55, 0.30), color(0.80, 0.58, 1.0, 0.14), color(0.6, 0.4, 1.0, 0)] as CFArray,
                      locations: [0, 0.5, 1])!
ctx.drawRadialGradient(halo, startCenter: haloCenter, startRadius: 0, endCenter: haloCenter, endRadius: moonRadius * 2.0, options: [])

// Stars: four-pointed sparkles and small dots.
func sparkle(_ c: CGPoint, _ r: CGFloat, _ alpha: CGFloat) {
    let path = CGMutablePath()
    let w = r * 0.22
    path.move(to: CGPoint(x: c.x, y: c.y + r))
    path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + w, y: c.y + w))
    path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + w, y: c.y - w))
    path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - w, y: c.y - w))
    path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - w, y: c.y + w))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: r * 0.8, color: color(1, 0.95, 0.8, alpha))
    ctx.addPath(path)
    ctx.setFillColor(color(1, 0.97, 0.88, alpha))
    ctx.fillPath()
    ctx.restoreGState()
}
func dot(_ c: CGPoint, _ r: CGFloat, _ alpha: CGFloat) {
    ctx.setFillColor(color(1, 1, 1, alpha))
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}
sparkle(CGPoint(x: 760, y: 770), 46, 1)
sparkle(CGPoint(x: 245, y: 300), 30, 0.9)
sparkle(CGPoint(x: 800, y: 330), 22, 0.8)
dot(CGPoint(x: 280, y: 760), 7, 0.85)
dot(CGPoint(x: 655, y: 845), 5, 0.7)
dot(CGPoint(x: 870, y: 560), 5, 0.7)
dot(CGPoint(x: 190, y: 520), 4, 0.6)
dot(CGPoint(x: 420, y: 200), 5, 0.6)
dot(CGPoint(x: 610, y: 230), 3.5, 0.55)

// Crescent: the moon disc minus an offset disc.
let moonRect = CGRect(x: moonCenter.x - moonRadius, y: moonCenter.y - moonRadius, width: moonRadius * 2, height: moonRadius * 2)
let cut: CGFloat = moonRadius * 0.92
let cutRect = CGRect(x: moonCenter.x + 115 - cut, y: moonCenter.y + 75 - cut, width: cut * 2, height: cut * 2)
let crescent = CGPath(ellipseIn: moonRect, transform: nil).subtracting(CGPath(ellipseIn: cutRect, transform: nil))

// Glow, a wide one then a tight one, then the lit surface on top.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 170, color: color(1.0, 0.80, 0.45, 0.7))
ctx.addPath(crescent)
ctx.setFillColor(color(1.0, 0.88, 0.6))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 80, color: color(1.0, 0.82, 0.45, 1))
ctx.addPath(crescent)
ctx.setFillColor(color(1.0, 0.88, 0.6))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(crescent)
ctx.clip()
let moonFill = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.99, 0.93), color(1.0, 0.89, 0.62), color(0.98, 0.74, 0.42)] as CFArray,
                          locations: [0, 0.55, 1])!
ctx.drawRadialGradient(moonFill, startCenter: CGPoint(x: moonCenter.x - 120, y: moonCenter.y + 110), startRadius: 0,
                       endCenter: moonCenter, endRadius: moonRadius * 1.25, options: [.drawsAfterEndLocation])
for (x, y, r) in [(-150.0, -40.0, 34.0), (-95.0, -150.0, 22.0), (-185.0, 70.0, 18.0), (-60.0, 150.0, 16.0)] {
    ctx.setFillColor(color(0.93, 0.70, 0.40, 0.35))
    ctx.fillEllipse(in: CGRect(x: moonCenter.x + x - r, y: moonCenter.y + y - r, width: r * 2, height: r * 2))
}
ctx.restoreGState()

// Subtle top highlight on the tile, like other macOS icons.
let shine = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0.10), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(shine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 620), options: [])
ctx.restoreGState()

// Thin inner border.
ctx.addPath(tilePath)
ctx.setStrokeColor(color(1, 1, 1, 0.08))
ctx.setLineWidth(2)
ctx.strokePath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// Draws the app icon, a shining moon sending out rays of light over a starry night, as a 1024 px PNG.
// Usage: swiftc -O scripts/app-icon.swift -o /tmp/app-icon && /tmp/app-icon icon1024.png [full|crescent]
// The installed icon is the crescent; "full" draws a full moon instead.
// then resize it into Limelight/macOS/Assets.xcassets/AppIcon.appiconset with sips.

import AppKit
import CoreGraphics

let crescentMode = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "crescent"
let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}
func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
    CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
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
let sky = CGGradient(colorsSpace: cs, colors: [color(0.04, 0.05, 0.17), color(0.12, 0.10, 0.34), color(0.28, 0.15, 0.46)] as CFArray,
                     locations: [0, 0.6, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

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
    ctx.fillEllipse(in: circle(c, r))
}
sparkle(CGPoint(x: 790, y: 800), 40, 1)
sparkle(CGPoint(x: 225, y: 245), 30, 0.9)
sparkle(CGPoint(x: 830, y: 270), 20, 0.8)
sparkle(CGPoint(x: 205, y: 800), 18, 0.75)
dot(CGPoint(x: 300, y: 860), 6, 0.8)
dot(CGPoint(x: 640, y: 875), 5, 0.7)
dot(CGPoint(x: 880, y: 560), 5, 0.7)
dot(CGPoint(x: 160, y: 520), 4, 0.6)
dot(CGPoint(x: 420, y: 165), 5, 0.6)
dot(CGPoint(x: 640, y: 170), 3.5, 0.55)
dot(CGPoint(x: 870, y: 420), 3.5, 0.5)
dot(CGPoint(x: 150, y: 380), 3.5, 0.5)

let moonCenter = crescentMode ? CGPoint(x: 545, y: 515) : CGPoint(x: 512, y: 512)
let moonRadius: CGFloat = crescentMode ? 225 : 190

// The lit outline the rays come from: the whole disc for a full moon, the outer arc for a crescent.
let cutRadius = moonRadius * 0.86
let cutCenter = CGPoint(x: moonCenter.x + 110, y: moonCenter.y + 72)
let moonShape: CGPath = crescentMode
    ? CGPath(ellipseIn: circle(moonCenter, moonRadius), transform: nil).subtracting(CGPath(ellipseIn: circle(cutCenter, cutRadius), transform: nil))
    : CGPath(ellipseIn: circle(moonCenter, moonRadius), transform: nil)
/// Angles, in degrees, of the lit outer edge.
let litArc: ClosedRange<CGFloat> = crescentMode ? 95...285 : 0...360

// Rays: beams that start at the moon's edge and fade out with distance, long and short in turn.
ctx.saveGState()
ctx.setBlendMode(.screen)
let rayCount = crescentMode ? 9 : 12
for i in 0..<rayCount {
    let t = (CGFloat(i) + 0.5) / CGFloat(rayCount)
    let degrees = crescentMode ? litArc.lowerBound + t * (litArc.upperBound - litArc.lowerBound) : t * 360
    let angle = degrees * .pi / 180
    let long = i % 2 == 0
    let length: CGFloat = moonRadius + (long ? 330 : 210)
    let halfWidth: CGFloat = (long ? 5.0 : 3.5) * .pi / 180
    let ray = CGMutablePath()
    ray.move(to: moonCenter)
    ray.addLine(to: CGPoint(x: moonCenter.x + cos(angle - halfWidth) * length, y: moonCenter.y + sin(angle - halfWidth) * length))
    ray.addLine(to: CGPoint(x: moonCenter.x + cos(angle + halfWidth) * length, y: moonCenter.y + sin(angle + halfWidth) * length))
    ray.closeSubpath()
    ctx.saveGState()
    ctx.addPath(ray)
    ctx.clip()
    let beam = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.93, 0.75, crescentMode ? (long ? 0.6 : 0.45) : (long ? 0.5 : 0.35)), color(1.0, 0.90, 0.70, 0.18), color(1.0, 0.90, 0.70, 0)] as CFArray,
                          locations: [0, 0.45, 1])!
    ctx.drawRadialGradient(beam, startCenter: moonCenter, startRadius: moonRadius, endCenter: moonCenter, endRadius: length, options: [])
    ctx.restoreGState()
}
ctx.restoreGState()

// Glow that follows the moon's shape: a wide one, then a tight one.
for (blur, alpha) in [(CGFloat(190), CGFloat(0.85)), (60, 1.0)] {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: blur, color: color(1.0, 0.86, 0.55, alpha))
    ctx.addPath(moonShape)
    ctx.setFillColor(color(1.0, 0.93, 0.75))
    ctx.fillPath()
    ctx.restoreGState()
}

// Lit surface, with soft seas and craters.
ctx.saveGState()
ctx.addPath(moonShape)
ctx.clip()
let moonFill = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.99, 0.94), color(1.0, 0.92, 0.70), color(0.98, 0.78, 0.48)] as CFArray,
                          locations: [0, 0.55, 1])!
ctx.drawRadialGradient(moonFill, startCenter: CGPoint(x: moonCenter.x - moonRadius * 0.45, y: moonCenter.y + moonRadius * 0.4), startRadius: 0,
                       endCenter: moonCenter, endRadius: moonRadius * 1.3, options: [.drawsAfterEndLocation])
let seas: [(CGFloat, CGFloat, CGFloat, CGFloat)] = crescentMode
    ? [(-0.62, -0.15, 0.16, 0.30), (-0.40, -0.62, 0.10, 0.25), (-0.80, 0.30, 0.08, 0.25)]
    : [(-0.30, 0.25, 0.26, 0.20), (0.28, 0.38, 0.16, 0.18), (0.08, -0.22, 0.24, 0.16), (-0.45, -0.38, 0.11, 0.18), (0.48, -0.12, 0.10, 0.16)]
for (x, y, r, alpha) in seas {
    ctx.setFillColor(color(0.90, 0.68, 0.42, alpha))
    ctx.fillEllipse(in: circle(CGPoint(x: moonCenter.x + x * moonRadius, y: moonCenter.y + y * moonRadius), r * moonRadius))
}
ctx.restoreGState()

// Subtle top highlight on the tile, like other macOS icons.
let shine = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0.08), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(shine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
ctx.restoreGState()

// Thin inner border.
ctx.addPath(tilePath)
ctx.setStrokeColor(color(1, 1, 1, 0.08))
ctx.setLineWidth(2)
ctx.strokePath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// Draws the app icon, a crescent moon sending out rays of light, as a 1024 px PNG.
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
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0, 0, 0, 0.3))
ctx.addPath(tilePath)
ctx.setFillColor(color(0.25, 0.30, 0.80))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Twilight sky: bright blue at the top to violet at the bottom.
let sky = CGGradient(colorsSpace: cs, colors: [color(0.22, 0.36, 0.92), color(0.38, 0.32, 0.90), color(0.62, 0.36, 0.88)] as CFArray,
                     locations: [0, 0.55, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

let moonCenter = CGPoint(x: 525, y: 515)
let moonRadius: CGFloat = 230

// Crescent: the moon disc minus an offset disc.
let moonRect = CGRect(x: moonCenter.x - moonRadius, y: moonCenter.y - moonRadius, width: moonRadius * 2, height: moonRadius * 2)
let cut: CGFloat = moonRadius * 0.86
let cutRect = CGRect(x: moonCenter.x + 112 - cut, y: moonCenter.y + 75 - cut, width: cut * 2, height: cut * 2)
let crescent = CGPath(ellipseIn: moonRect, transform: nil).subtracting(CGPath(ellipseIn: cutRect, transform: nil))
/// Rays and light come from the middle of the crescent, not of the whole moon, so no disc shows.
let lightCenter = CGPoint(x: moonCenter.x - 120, y: moonCenter.y - 55)

// Soft light around the crescent.
let glow = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.92, 0.75, 0.45), color(1.0, 0.86, 0.66, 0.18), color(1.0, 0.80, 0.60, 0)] as CFArray,
                      locations: [0, 0.45, 1])!
ctx.drawRadialGradient(glow, startCenter: lightCenter, startRadius: 0, endCenter: lightCenter, endRadius: 520, options: [])

// Rays: long and short beams fanning out from the crescent, fading in past its edge and out with distance.
ctx.saveGState()
ctx.setBlendMode(.screen)
let rayCount = 12
for i in 0..<rayCount {
    let angle = CGFloat(i) / CGFloat(rayCount) * 2 * .pi + .pi / 12
    let long = i % 2 == 0
    let length: CGFloat = long ? 600 : 460
    let halfWidth: CGFloat = (long ? 4.5 : 3.0) * .pi / 180
    let ray = CGMutablePath()
    ray.move(to: lightCenter)
    ray.addLine(to: CGPoint(x: lightCenter.x + cos(angle - halfWidth) * length, y: lightCenter.y + sin(angle - halfWidth) * length))
    ray.addLine(to: CGPoint(x: lightCenter.x + cos(angle + halfWidth) * length, y: lightCenter.y + sin(angle + halfWidth) * length))
    ray.closeSubpath()
    ctx.saveGState()
    ctx.addPath(ray)
    ctx.clip()
    let beam = CGGradient(colorsSpace: cs, colors: [color(1.0, 0.95, 0.80, 0), color(1.0, 0.95, 0.80, long ? 0.55 : 0.40), color(1.0, 0.92, 0.75, 0)] as CFArray,
                          locations: [0, 0.3, 1])!
    ctx.drawRadialGradient(beam, startCenter: lightCenter, startRadius: 150, endCenter: lightCenter, endRadius: length, options: [])
    ctx.restoreGState()
}
ctx.restoreGState()

// Glow that follows the crescent's shape: a wide one, then a tight one.
for (blur, alpha) in [(CGFloat(180), CGFloat(0.9)), (70, 1.0)] {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: blur, color: color(1.0, 0.90, 0.65, alpha))
    ctx.addPath(crescent)
    ctx.setFillColor(color(1.0, 0.95, 0.80))
    ctx.fillPath()
    ctx.restoreGState()
}

ctx.saveGState()
ctx.addPath(crescent)
ctx.clip()
let moonFill = CGGradient(colorsSpace: cs, colors: [color(1.0, 1.0, 0.97), color(1.0, 0.93, 0.70), color(1.0, 0.80, 0.48)] as CFArray,
                          locations: [0, 0.5, 1])!
ctx.drawRadialGradient(moonFill, startCenter: CGPoint(x: moonCenter.x - 120, y: moonCenter.y + 90), startRadius: 0,
                       endCenter: moonCenter, endRadius: moonRadius * 1.25, options: [.drawsAfterEndLocation])
ctx.restoreGState()

// Subtle top highlight on the tile, like other macOS icons.
let shine = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0.12), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(shine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 620), options: [])
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

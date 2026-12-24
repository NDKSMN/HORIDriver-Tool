// Draws the HORIDriver Tool app icon: a normal black steering wheel on a
// transparent background.  Nothing else: no tile, no hub box, no buttons.
// Full circle rim, one straight line across (left to right) and one line
// going down from the center to the bottom of the circle (no line going up).
// Usage: swiftc -O make_icon.swift -o make_icon && ./make_icon AppIcon-1024.png
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let S = 1024
let space = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fputs("cannot create context\n", stderr)
    exit(1)
}

// Transparent background.
ctx.clear(CGRect(x: 0, y: 0, width: S, height: S))
// Top-left origin coordinates (y goes down).
ctx.translateBy(x: 0, y: CGFloat(S))
ctx.scaleBy(x: 1, y: -1)
ctx.setShouldAntialias(true)

let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
let stroke: CGFloat = 92
ctx.setStrokeColor(black)
ctx.setLineWidth(stroke)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

// Rim: a full circle.
let cx: CGFloat = 512
let cy: CGFloat = 512
let radius: CGFloat = 330
ctx.addEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
ctx.strokePath()

// One straight line across the circle, left to right through the center.
ctx.move(to: CGPoint(x: cx - radius, y: cy))
ctx.addLine(to: CGPoint(x: cx + radius, y: cy))
ctx.strokePath()

// One straight line going down from the center to the bottom of the circle.
// No line goes up, no hub box, no buttons.
ctx.move(to: CGPoint(x: cx, y: cy))
ctx.addLine(to: CGPoint(x: cx, y: cy + radius))
ctx.strokePath()

guard let image = ctx.makeImage() else { exit(1) }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fputs("cannot create \(outPath)\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, image, nil)
if !CGImageDestinationFinalize(dest) {
    fputs("cannot write \(outPath)\n", stderr)
    exit(1)
}
print("wrote \(outPath)")

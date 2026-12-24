// Draws the HORIDriver Tool app icon: a minimal black steering wheel on a
// transparent background.  Nothing else: no tile, no hub box, no buttons.
// Only a curved rim line from left to right and a center spoke going down.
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
let stroke: CGFloat = 96
ctx.setStrokeColor(black)
ctx.setLineWidth(stroke)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

// Rim: one curved stroke from left to right, like the top of a real wheel.
// Angles are in the flipped (y-down) space: 180 deg = left, 270 deg = top,
// 360 deg = right.  The rim opens at the bottom like a real steering wheel.
let rimCenter = CGPoint(x: 512, y: 520)
let rimRadius: CGFloat = 330
ctx.addArc(center: rimCenter, radius: rimRadius,
           startAngle: CGFloat.pi * 0.78, endAngle: CGFloat.pi * 2.22,
           clockwise: false)
ctx.strokePath()

// Center spoke: one straight line going down from the middle of the rim.
// No line goes up, no hub box, no buttons.
let topY = rimCenter.y - rimRadius
let bottomY: CGFloat = 884
ctx.move(to: CGPoint(x: 512, y: topY + stroke * 0.5))
ctx.addLine(to: CGPoint(x: 512, y: bottomY - stroke * 0.5))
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

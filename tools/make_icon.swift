// Draws the app icon (1024 px PNG). Used by tools/make_icon.sh.
import AppKit

let size = 1024.0
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Body: macOS icon grid (824 px square, ~22% corner radius) with a soft vertical gradient.
let inset = 100.0
let body = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1),
                                   CGColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)] as CFArray,
                          locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size - inset), end: CGPoint(x: 0, y: inset), options: [])
ctx.restoreGState()

// Trackpad outline.
let pad = CGRect(x: 232, y: 300, width: 560, height: 380)
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
ctx.setLineWidth(20)
ctx.addPath(CGPath(roundedRect: pad, cornerWidth: 52, cornerHeight: 52, transform: nil))
ctx.strokePath()

// Fingertip and ripples, kept inside the pad.
let center = CGPoint(x: 512, y: 490)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: pad.insetBy(dx: 14, dy: 14), cornerWidth: 40, cornerHeight: 40, transform: nil))
ctx.clip()
// Ember ripples (Thrum's brand colour), brightest next to the finger.
for (i, r) in [78.0, 128, 178, 228].enumerated() {
    ctx.setStrokeColor(CGColor(red: 1.0, green: 0.42 + 0.06 * Double(i), blue: 0.24 + 0.04 * Double(i), alpha: 0.95 - 0.2 * Double(i)))
    ctx.setLineWidth(14 - Double(i) * 1.8)
    ctx.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    ctx.strokePath()
}
ctx.restoreGState()
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: center.x - 30, y: center.y - 30, width: 60, height: 60))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("icon → \(out)")

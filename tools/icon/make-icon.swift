// Renders the RYKEN app icon (1024 px PNG) with CoreGraphics.
// Usage: swift tools/icon/make-icon.swift <output.png>
//
// Concept: a bench instrument's screen. A graphite macOS squircle holds a
// dark screen with a faint grid and one brand-red charging-power trace
// (ramp, plateau with ripple, step down, taper). A USB-C port sits below.
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Top-left origin, like the design coordinates below.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

// macOS icon grid: 824 px body centered on the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow under the body.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: rgb(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(rgb(0x202227)); ctx.fillPath()
ctx.restoreGState()

// Body: graphite, lighter at the top.
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x3A3D44), rgb(0x24262B), rgb(0x18191D)], [0, 0.55, 1]),
                       start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
ctx.restoreGState()
// Rim light along the top edge.
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
ctx.setLineWidth(3)
ctx.replacePathWithStrokedPath(); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0.0)], [0, 0.35]),
                       start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
ctx.restoreGState()

// Screen.
let screen = CGRect(x: 172, y: 190, width: 680, height: 500)
let screenPath = CGPath(roundedRect: screen, cornerWidth: 108, cornerHeight: 108, transform: nil)
ctx.saveGState()
ctx.addPath(screenPath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x0B0C0F), rgb(0x131519)], [0, 1]),
                       start: CGPoint(x: 0, y: screen.minY), end: CGPoint(x: 0, y: screen.maxY), options: [])
// Grid.
ctx.setStrokeColor(rgb(0xFFFFFF, 0.07)); ctx.setLineWidth(2)
var gx = screen.minX + 85
while gx < screen.maxX { ctx.move(to: CGPoint(x: gx, y: screen.minY)); ctx.addLine(to: CGPoint(x: gx, y: screen.maxY)); gx += 85 }
var gy = screen.minY + 83
while gy < screen.maxY { ctx.move(to: CGPoint(x: screen.minX, y: gy)); ctx.addLine(to: CGPoint(x: screen.maxX, y: gy)); gy += 83 }
ctx.strokePath()

// Charging power trace: low, fast ramp, plateau with ripple, step down, taper.
let trace = CGMutablePath()
let x0 = screen.minX - 10
trace.move(to: CGPoint(x: x0, y: 600))
trace.addLine(to: CGPoint(x: 240, y: 600))
trace.addCurve(to: CGPoint(x: 300, y: 330), control1: CGPoint(x: 268, y: 600), control2: CGPoint(x: 270, y: 330))
var px: CGFloat = 300
for k in 0..<5 {
    let amp: CGFloat = k % 2 == 0 ? 10 : -8
    trace.addQuadCurve(to: CGPoint(x: px + 52, y: 332), control: CGPoint(x: px + 26, y: 332 + amp))
    px += 52
}
trace.addCurve(to: CGPoint(x: 610, y: 420), control1: CGPoint(x: 580, y: 332), control2: CGPoint(x: 584, y: 420))
trace.addCurve(to: CGPoint(x: screen.maxX + 10, y: 560), control1: CGPoint(x: 700, y: 420), control2: CGPoint(x: 760, y: 548))

// Area under the trace.
let area = trace.mutableCopy()!
area.addLine(to: CGPoint(x: screen.maxX + 10, y: screen.maxY))
area.addLine(to: CGPoint(x: x0, y: screen.maxY))
area.closeSubpath()
ctx.saveGState()
ctx.addPath(area); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xE5262E, 0.32), rgb(0xE5262E, 0.0)], [0, 1]),
                       start: CGPoint(x: 0, y: 330), end: CGPoint(x: 0, y: screen.maxY), options: [])
ctx.restoreGState()

// Glow, then the line.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 34, color: rgb(0xFF3B3F, 0.85))
ctx.addPath(trace); ctx.setStrokeColor(rgb(0xF0333A)); ctx.setLineWidth(22)
ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
ctx.restoreGState()
ctx.addPath(trace); ctx.setStrokeColor(rgb(0xFF6B6E)); ctx.setLineWidth(6)
ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
ctx.restoreGState()

// Screen bezel: dark edge plus a faint lower highlight, so it sits inset.
ctx.addPath(screenPath); ctx.setStrokeColor(rgb(0x000000, 0.6)); ctx.setLineWidth(4); ctx.strokePath()
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: screen.insetBy(dx: -4, dy: -4), cornerWidth: 112, cornerHeight: 112, transform: nil))
ctx.setLineWidth(2); ctx.replacePathWithStrokedPath(); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.0), rgb(0xFFFFFF, 0.14)], [0.5, 1]),
                       start: CGPoint(x: 0, y: screen.minY), end: CGPoint(x: 0, y: screen.maxY), options: [])
ctx.restoreGState()

// USB-C port.
let port = CGRect(x: 512 - 118, y: 762, width: 236, height: 74)
let portPath = CGPath(roundedRect: port, cornerWidth: 37, cornerHeight: 37, transform: nil)
ctx.saveGState()
ctx.addPath(portPath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x9EA3AC), rgb(0x5D626B)], [0, 1]),
                       start: CGPoint(x: 0, y: port.minY), end: CGPoint(x: 0, y: port.maxY), options: [])
ctx.restoreGState()
let hole = port.insetBy(dx: 9, dy: 9)
ctx.addPath(CGPath(roundedRect: hole, cornerWidth: 28, cornerHeight: 28, transform: nil))
ctx.setFillColor(rgb(0x08090B)); ctx.fillPath()
let tongue = CGRect(x: 512 - 70, y: port.midY - 8, width: 140, height: 16)
ctx.addPath(CGPath(roundedRect: tongue, cornerWidth: 8, cornerHeight: 8, transform: nil))
ctx.setFillColor(rgb(0x3C4048)); ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")

// Regenerates the app icon PNG: swift icon.swift icon.png, then iconset + iconutil into Pith.icns.
import AppKit
let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.30, green: 0.55, blue: 1.0, alpha: 1),
           ending: NSColor(srgbRed: 0.20, green: 0.15, blue: 0.62, alpha: 1))!.draw(in: squircle, angle: -90)
// Radial wheel: six wedges with gaps, like Pith's drop wheel
let c = NSPoint(x: 512, y: 512), outer = 300.0, inner = 130.0, gap = 7.0
for i in 0..<6 {
    let a0 = Double(i) * 60 + 90 + gap / 2, a1 = a0 + 60 - gap
    let p = NSBezierPath()
    p.appendArc(withCenter: c, radius: outer, startAngle: a0, endAngle: a1)
    p.appendArc(withCenter: c, radius: inner, startAngle: a1, endAngle: a0, clockwise: true)
    p.close()
    NSColor.white.withAlphaComponent(i == 0 ? 1 : 0.28 + Double(i) * 0.06).setFill()
    p.fill()
}
// The pith: solid core
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: c.x - 78, y: c.y - 78, width: 156, height: 156)).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

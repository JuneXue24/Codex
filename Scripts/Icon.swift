import AppKit

let size = 1024
let rep = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
func color(_ i: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat((i >> 16) & 255) / 255, green: CGFloat((i >> 8) & 255) / 255,
    blue: CGFloat(i & 255) / 255, alpha: 1)
}
let base = NSBezierPath(
  roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872), xRadius: 194, yRadius: 194)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
shadow.shadowBlurRadius = 25
shadow.shadowOffset = NSSize(width: 0, height: -13)
shadow.set()
color(0x234D40).setFill()
base.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: color(0x497E60), ending: color(0x204639))!.draw(in: base, angle: -65)
func polygon(_ points: [(Int, Int)], _ fill: Int) {
  let p = NSBezierPath()
  for (i, xy) in points.enumerated() {
    let v = NSPoint(x: xy.0, y: 1024 - xy.1)
    if i == 0 { p.move(to: v) } else { p.line(to: v) }
  }
  p.close()
  color(fill).setFill()
  p.fill()
}
polygon([(230, 567), (551, 399), (790, 525), (475, 707)], 0x83AA8C)
polygon([(230, 567), (475, 692), (475, 827), (230, 697)], 0xD7E7CB)
polygon([(475, 692), (790, 525), (790, 662), (475, 827)], 0xA0C49F)
polygon([(266, 460), (555, 306), (754, 407), (461, 573)], 0xF3F0D6)
polygon([(345, 327), (568, 209), (716, 282), (490, 408)], 0xF1CD86)
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(
  to: URL(fileURLWithPath: CommandLine.arguments[1]))

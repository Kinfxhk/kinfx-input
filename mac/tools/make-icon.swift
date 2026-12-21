import Cocoa

// Renders a crisp Retina (@1x 16pt + @2x 32px) template TIFF for the macOS menu bar.
func renderRep(pixels: Int) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
  )!
  rep.size = NSSize(width: 16, height: 16)
  NSGraphicsContext.saveGraphicsState()
  if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
    NSGraphicsContext.current = ctx
    ctx.shouldAntialias = true
    let font = NSFont(name: "PingFang HK", size: 13.5) ?? .systemFont(ofSize: 13.5, weight: .medium)
    let s = NSAttributedString(string: "速", attributes: [.font: font, .foregroundColor: NSColor.black])
    let b = s.size()
    s.draw(at: NSPoint(x: (16 - b.width) / 2, y: (16 - b.height) / 2 - 0.5))
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep
}

let img = NSImage(size: NSSize(width: 16, height: 16))
img.addRepresentation(renderRep(pixels: 16))
img.addRepresentation(renderRep(pixels: 32))
img.isTemplate = true
try! img.tiffRepresentation(using: .lzw, factor: 1.0)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

import Cocoa

// Generates a macOS HIG-compliant AppIcon.icns and Assets.xcassets AppIcon.appiconset
// from the 1024x1024 full-bleed brand artwork.
// Usage: swift make-app-icon.swift <source-1024.png> <out-AppIcon.icns> <out-Assets.xcassets>
guard CommandLine.arguments.count == 4 else {
  fputs("usage: make-app-icon.swift <src.png> <out.icns> <out.xcassets>\n", stderr)
  exit(2)
}

let srcPath = CommandLine.arguments[1]
let outIcns = CommandLine.arguments[2]
let outXcassets = CommandLine.arguments[3]

guard let srcImg = NSImage(contentsOfFile: srcPath) else {
  fputs("failed to load source icon: \(srcPath)\n", stderr)
  exit(1)
}

func renderMacIcon(px: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
  )!
  rep.size = NSSize(width: px, height: px)
  let s = CGFloat(px)
  // macOS HIG App Icon template proportions: 824/1024 body with ~22.5% continuous corner radius.
  let inset = s * (100.0 / 1024.0)
  let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
  let radius = rect.width * 0.2237
  let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

  NSGraphicsContext.saveGraphicsState()
  if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    ctx.shouldAntialias = true

    // Soft macOS dock shadow beneath the squircle body.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -s * (12.0 / 1024.0))
    shadow.shadowBlurRadius = s * (22.0 / 1024.0)
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Clip full-bleed artwork cleanly inside the HIG squircle.
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    srcImg.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    // Subtle crisp inner edge highlight for Dark & Light mode contrast.
    let strokeWidth = max(1.0, s * (2.0 / 1024.0))
    let innerRect = rect.insetBy(dx: strokeWidth * 0.5, dy: strokeWidth * 0.5)
    let innerPath = NSBezierPath(
      roundedRect: innerRect,
      xRadius: max(1, radius - strokeWidth * 0.5),
      yRadius: max(1, radius - strokeWidth * 0.5)
    )
    innerPath.lineWidth = strokeWidth
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    innerPath.stroke()
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let tmpDir = NSTemporaryDirectory() + "kinfx-icon-\(ProcessInfo.processInfo.processIdentifier).iconset"
try? fm.removeItem(atPath: tmpDir)
try fm.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)

let iconsetSpecs: [(name: String, pt: String, scale: String, px: Int)] = [
  ("icon_16x16.png",      "16x16",   "1x", 16),
  ("icon_16x16@2x.png",   "16x16",   "2x", 32),
  ("icon_32x32.png",      "32x32",   "1x", 32),
  ("icon_32x32@2x.png",   "32x32",   "2x", 64),
  ("icon_128x128.png",    "128x128", "1x", 128),
  ("icon_128x128@2x.png", "128x128", "2x", 256),
  ("icon_256x256.png",    "256x256", "1x", 256),
  ("icon_256x256@2x.png", "256x256", "2x", 512),
  ("icon_512x512.png",    "512x512", "1x", 512),
  ("icon_512x512@2x.png", "512x512", "2x", 1024),
]

let appiconsetDir = outXcassets + "/AppIcon.appiconset"
try fm.createDirectory(atPath: appiconsetDir, withIntermediateDirectories: true)

var cache: [Int: Data] = [:]
var imagesJson: [[String: String]] = []

for spec in iconsetSpecs {
  let data = cache[spec.px] ?? {
    let d = renderMacIcon(px: spec.px)
    cache[spec.px] = d
    return d
  }()
  try data.write(to: URL(fileURLWithPath: tmpDir + "/" + spec.name))
  try data.write(to: URL(fileURLWithPath: appiconsetDir + "/" + spec.name))
  imagesJson.append([
    "filename": spec.name,
    "idiom": "mac",
    "scale": spec.scale,
    "size": spec.pt,
  ])
}

let rootContents: [String: Any] = ["info": ["author": "xcode", "version": 1]]
let appIconContents: [String: Any] = ["images": imagesJson, "info": ["author": "xcode", "version": 1]]

let rootData = try JSONSerialization.data(withJSONObject: rootContents, options: [.prettyPrinted, .sortedKeys])
let appIconData = try JSONSerialization.data(withJSONObject: appIconContents, options: [.prettyPrinted, .sortedKeys])
try rootData.write(to: URL(fileURLWithPath: outXcassets + "/Contents.json"))
try appIconData.write(to: URL(fileURLWithPath: appiconsetDir + "/Contents.json"))

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir, "-o", outIcns]
try proc.run()
proc.waitUntilExit()
try? fm.removeItem(atPath: tmpDir)
if proc.terminationStatus != 0 {
  fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
  exit(proc.terminationStatus)
}
print("generated \(outIcns) and \(appiconsetDir)")

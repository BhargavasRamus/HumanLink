import AppKit

// Deterministic vector artwork; regenerate with `swift Scripts/generate-app-icon.swift`.
let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
let catalog = root.appendingPathComponent("Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)

func icon(size: Int, mac: Bool) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(size) / 1024
    let transform = NSAffineTransform(); transform.scale(by: scale); transform.concat()
    let parchment = NSColor(calibratedRed: 0.97, green: 0.92, blue: 0.81, alpha: 1)
    let paper = NSColor(calibratedRed: 0.995, green: 0.97, blue: 0.89, alpha: 1)
    let brown = NSColor(calibratedRed: 0.36, green: 0.26, blue: 0.18, alpha: 1)
    let red = NSColor(calibratedRed: 0.78, green: 0.12, blue: 0.16, alpha: 1)
    let outer = mac ? NSRect(x: 56, y: 56, width: 912, height: 912) : NSRect(x: 0, y: 0, width: 1024, height: 1024)
    if mac {
        let shadow = NSShadow(); shadow.shadowColor = brown.withAlphaComponent(0.24); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12)
        shadow.set()
    }
    parchment.setFill()
    NSBezierPath(roundedRect: outer, xRadius: mac ? 205 : 0, yRadius: mac ? 205 : 0).fill()
    NSShadow().set()
    let page = NSBezierPath(roundedRect: NSRect(x: 220, y: 160, width: 584, height: 704), xRadius: 30, yRadius: 30)
    let shadow = NSShadow(); shadow.shadowColor = brown.withAlphaComponent(0.16); shadow.shadowBlurRadius = 26; shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set(); paper.setFill(); page.fill(); NSShadow().set()
    brown.withAlphaComponent(0.15).setStroke(); page.lineWidth = 3; page.stroke()
    let rules = NSBezierPath()
    for y in stride(from: 260, through: 780, by: 65) { rules.move(to: NSPoint(x: 260, y: y)); rules.line(to: NSPoint(x: 764, y: y)) }
    brown.withAlphaComponent(0.18).setStroke(); rules.lineWidth = 3; rules.stroke()
    let margin = NSBezierPath(); margin.move(to: NSPoint(x: 320, y: 200)); margin.line(to: NSPoint(x: 320, y: 824))
    red.withAlphaComponent(0.25).setStroke(); margin.lineWidth = 3; margin.stroke()
    let thread = NSBezierPath()
    thread.move(to: NSPoint(x: 260, y: 300))
    thread.curve(to: NSPoint(x: 764, y: 724), controlPoint1: NSPoint(x: 830, y: 120), controlPoint2: NSPoint(x: 194, y: 904))
    shadow.shadowColor = red.withAlphaComponent(0.15); shadow.shadowBlurRadius = 9; shadow.shadowOffset = NSSize(width: 0, height: -5); shadow.set()
    red.setStroke(); thread.lineWidth = 32; thread.lineCapStyle = .round; thread.stroke(); NSShadow().set()
    for center in [NSPoint(x: 260, y: 300), NSPoint(x: 764, y: 724)] {
        brown.withAlphaComponent(0.14).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 35, y: center.y - 42, width: 76, height: 76)).fill()
        red.setFill(); NSBezierPath(ovalIn: NSRect(x: center.x - 34, y: center.y - 34, width: 68, height: 68)).fill()
        paper.withAlphaComponent(0.85).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 13, y: center.y + 4, width: 14, height: 14)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    var output = bitmap
    if !mac {
        guard let rgb = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let source = bitmap.bitmapData, let destination = rgb.bitmapData else { throw CocoaError(.fileWriteUnknown) }
        for y in 0..<size {
            for x in 0..<size {
                let input = y * bitmap.bytesPerRow + x * 4
                let target = y * rgb.bytesPerRow + x * 3
                for channel in 0..<3 { destination[target + channel] = source[input + channel] }
            }
        }
        output = rgb
    }
    guard let data = output.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

var images: [[String: String]] = []
let iosName = "AppIcon-iOS-1024.png"
try icon(size: 1024, mac: false).write(to: catalog.appendingPathComponent(iosName))
images.append(["filename": iosName, "idiom": "universal", "platform": "ios", "size": "1024x1024"])
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "AppIcon-mac-\(points)@\(scale)x.png"
        try icon(size: points * scale, mac: true).write(to: catalog.appendingPathComponent(name))
        images.append(["filename": name, "idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x"])
    }
}
let metadata: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(to: catalog.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: .prettyPrinted)
    .write(to: catalog.deletingLastPathComponent().appendingPathComponent("Contents.json"))
print("Generated iOS and Mac app icons.")

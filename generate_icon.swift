import AppKit

let outDir = CommandLine.arguments[1]
let iconsetDir = "\(outDir)/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconsetDir)
try! FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let corner = s * 0.22
    let path = NSBezierPath(roundedRect: bgRect, xRadius: corner, yRadius: corner)

    // Cool blue-teal macOS gradient
    let grad = NSGradient(colors: [
        NSColor(calibratedRed: 0.08, green: 0.56, blue: 0.96, alpha: 1.0),
        NSColor(calibratedRed: 0.05, green: 0.28, blue: 0.68, alpha: 1.0)
    ])!
    grad.draw(in: path, angle: -90)

    // Subtle glossy rim
    NSColor.white.withAlphaComponent(0.22).setStroke()
    path.lineWidth = max(1, s * 0.015)
    path.stroke()

    // Inner dark ring housing
    let ringInset = s * 0.20
    let ringRect = rect.insetBy(dx: ringInset, dy: ringInset)
    let ring = NSBezierPath(ovalIn: ringRect)
    NSColor.black.withAlphaComponent(0.22).setFill()
    ring.fill()

    // Crisp white SF Symbol fanblades.fill centered
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.50, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let sym = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let symSize = sym.size
        let drawRect = NSRect(
            x: (s - symSize.width) / 2.0,
            y: (s - symSize.height) / 2.0,
            width: symSize.width,
            height: symSize.height
        )
        sym.draw(in: drawRect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (sz, name) in specs {
    let data = renderIcon(size: sz)
    try! data.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(name)"))
}
print("Generated iconset at \(iconsetDir)")

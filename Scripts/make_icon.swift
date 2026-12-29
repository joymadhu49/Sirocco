// Renders the app icon: the menu bar fan in white on the app's teal and blue.
// Run from the project root through Scripts/make-icon.sh.
import AppKit

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let s = size / 1024
    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    let squircle = NSBezierPath(roundedRect: bounds.insetBy(dx: 100 * s, dy: 100 * s), xRadius: 185 * s, yRadius: 185 * s)
    // The app's colours, teal to blue, lit from above.
    NSGradient(colors: [NSColor(srgbRed: 0.42, green: 0.90, blue: 0.86, alpha: 1),
                        NSColor(srgbRed: 0.08, green: 0.66, blue: 0.80, alpha: 1),
                        NSColor(srgbRed: 0.07, green: 0.36, blue: 0.86, alpha: 1)],
               atLocations: [0, 0.45, 1], colorSpace: .sRGB)!.draw(in: squircle, angle: -70)

    let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 104 * s, dy: 104 * s), xRadius: 181 * s, yRadius: 181 * s)
    edge.lineWidth = 6 * s
    NSColor.white.withAlphaComponent(0.28).setStroke()
    edge.stroke()

    let config = NSImage.SymbolConfiguration(pointSize: 430 * s, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    if let fan = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        fan.draw(in: NSRect(x: (size - fan.size.width) / 2, y: (size - fan.size.height) / 2,
                            width: fan.size.width, height: fan.size.height))
    }
    image.unlockFocus()
    return image
}

func png(_ image: NSImage) -> Data {
    NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: "build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! png(drawIcon(size: CGFloat(base * scale))).write(to: iconset.appendingPathComponent(name))
    }
}
try! png(drawIcon(size: 512)).write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))

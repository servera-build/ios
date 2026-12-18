// Draws the background of Servera.dmg's window (docs/mac.md): the dashboard's subtle background,
// and a hairline arrow from the app's place to Applications'. No words: the two icons and the arrow
// say what to do. Writes a 1x and a 2x PNG, which scripts/mac-release.sh joins into one TIFF.
//
// Usage: swift tools/mac/make-dmg-background.swift <out dir>
import AppKit

let size = CGSize(width: 600, height: 380)
// Where dmgbuild puts the icons (scripts/dmg-settings.py), in points from the top left.
let appCenter = CGPoint(x: 165, y: 160)
let applicationsCenter = CGPoint(x: 435, y: 160)
let iconSize: CGFloat = 112

// The dashboard's light tokens (web/src/index.css): --bg-subtle and --fg-subtle.
let background = NSColor(srgbRed: 0xf5 / 255, green: 0xf5 / 255, blue: 0xf7 / 255, alpha: 1)
let ink = NSColor(srgbRed: 0x0a / 255, green: 0x0a / 255, blue: 0x0b / 255, alpha: 0.28)

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    // Top-left origin, as Finder lays out the icons.
    cg.translateBy(x: 0, y: size.height)
    cg.scaleBy(x: 1, y: -1)

    background.setFill()
    cg.fill(CGRect(origin: .zero, size: size))

    // The arrow: from just past the app's icon to just before Applications', at the icons' middle.
    let gap: CGFloat = 22
    let start = CGPoint(x: appCenter.x + iconSize / 2 + gap, y: appCenter.y)
    let end = CGPoint(x: applicationsCenter.x - iconSize / 2 - gap, y: applicationsCenter.y)
    let head: CGFloat = 7
    cg.setStrokeColor(ink.cgColor)
    cg.setLineWidth(1.5)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.move(to: start)
    cg.addLine(to: end)
    cg.move(to: CGPoint(x: end.x - head, y: end.y - head))
    cg.addLine(to: end)
    cg.addLine(to: CGPoint(x: end.x - head, y: end.y + head))
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
try render(scale: 1).write(to: out.appendingPathComponent("background.png"))
try render(scale: 2).write(to: out.appendingPathComponent("background@2x.png"))

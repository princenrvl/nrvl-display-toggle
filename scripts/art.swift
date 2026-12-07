// Draws the release artwork.
//   swift art.swift icon <out.png>          1024×1024 app icon
//   swift art.swift dmg  <out.png> <scale>  installer window background (660×400 points)
import AppKit

let args = CommandLine.arguments
guard args.count >= 3 else { fatalError("usage: swift art.swift icon|dmg <out.png> [scale]") }

func render(width: CGFloat, height: CGFloat, scale: CGFloat, draw: @escaping (NSRect) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
}

func drawCentered(_ image: NSImage, at center: NSPoint) {
    image.draw(in: NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                          width: image.size.width, height: image.size.height))
}

func drawText(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerX: CGFloat, y: CGFloat) {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    let width = (text as NSString).size(withAttributes: attrs).width
    (text as NSString).draw(at: NSPoint(x: centerX - width / 2, y: y), withAttributes: attrs)
}

let accent = NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.72, alpha: 1) // NRVL teal
let data: Data

switch args[1] {
case "icon":
    data = render(width: 1024, height: 1024, scale: 1) { rect in
        let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 100, dy: 100), xRadius: 185, yRadius: 185) // macOS icon grid margin
        NSGradient(starting: NSColor(calibratedWhite: 0.24, alpha: 1), ending: NSColor(calibratedWhite: 0.07, alpha: 1))!.draw(in: tile, angle: -90)
        NSColor(calibratedWhite: 1, alpha: 0.08).setStroke()
        tile.lineWidth = 4
        tile.stroke()
        drawCentered(symbol("display.2", size: 400, weight: .medium, color: .white), at: NSPoint(x: 512, y: 540))
        // A teal bar under the screens: the "switch" in the name.
        accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: 352, y: 262, width: 320, height: 26), xRadius: 13, yRadius: 13).fill()
    }
case "dmg":
    let scale = args.count > 3 ? CGFloat(Double(args[3]) ?? 1) : 1
    data = render(width: 660, height: 400, scale: scale) { rect in
        NSGradient(starting: NSColor(calibratedWhite: 0.98, alpha: 1), ending: NSColor(calibratedWhite: 0.91, alpha: 1))!.draw(in: rect, angle: -90)
        drawText("NRVL Display Toggle", size: 22, weight: .semibold, color: NSColor(calibratedWhite: 0.12, alpha: 1), centerX: 330, y: 330)
        drawText("Drag the app onto Applications to install", size: 13, weight: .regular, color: NSColor(calibratedWhite: 0.40, alpha: 1), centerX: 330, y: 305)
        // Icons sit at (165, 200) and (495, 200) in Finder's top-left coordinates, i.e. y = 200 from the bottom here too.
        drawCentered(symbol("arrow.right", size: 40, weight: .semibold, color: accent), at: NSPoint(x: 330, y: 200))
        drawText("Open source · NRVL Apps · Created by NRVL in NRVL Labs", size: 11, weight: .regular, color: NSColor(calibratedWhite: 0.50, alpha: 1), centerX: 330, y: 28)
    }
default:
    fatalError("unknown artwork: \(args[1])")
}
try data.write(to: URL(fileURLWithPath: args[2]))

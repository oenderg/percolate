// Draws the Percolate app icon layers from BrandCupMark. Run from the repo root:
//
//   swiftc -parse-as-library -o /tmp/make-icon fork/make-icon.swift \
//     fork/overlay/Sources/Percolate/BrandCupMark.swift && /tmp/make-icon
import AppKit

@main
struct MakeIcon {
    struct Palette { let top, bottom, pot, band, steam: NSColor }

    static func srgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    static let light = Palette(top: srgb(0xDDF3F0), bottom: srgb(0x9FD6D0), pot: srgb(0x12454A),
                               band: srgb(0xF2C14E), steam: srgb(0x2F7F85))
    static let dark = Palette(top: srgb(0x14474C), bottom: srgb(0x07191C), pot: srgb(0xE4F5F3),
                              band: srgb(0xE0A526), steam: srgb(0x7CC9C6))

    static func render(_ layer: String, _ palette: Palette) -> Data {
        let size: CGFloat = 1024
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        if layer == "background" {
            NSGradient(starting: palette.top, ending: palette.bottom)!
                .draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -90)
        } else {
            let ink = BrandCupMark.fullInk
            let scale = size * 0.60 / ink.height
            ctx.translateBy(x: size / 2, y: size / 2)
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: -ink.midX, y: -ink.midY)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            func stroke(_ path: CGPath, _ width: CGFloat) {
                ctx.setLineWidth(width)
                ctx.addPath(path)
                ctx.strokePath()
            }
            if layer == "cup" {
                ctx.setFillColor(palette.pot.cgColor)
                ctx.setStrokeColor(palette.pot.cgColor)
                ctx.addPath(BrandCupMark.cup())
                ctx.fillPath()
                stroke(BrandCupMark.handle(), BrandCupMark.outlineWidth)
                stroke(BrandCupMark.saucer(), BrandCupMark.saucerWidth)
                ctx.setFillColor(palette.band.cgColor)
                ctx.addPath(BrandCupMark.crema())
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(palette.steam.cgColor)
                BrandCupMark.steamWisps().forEach { stroke($0, BrandCupMark.steamWidth) }
            }
        }
        return rep.representation(using: .png, properties: [:])!
    }

    static func main() throws {
        let assets = URL(fileURLWithPath: "fork/overlay/Sources/Percolate/AppIcon.icon/Assets")
        for layer in ["background", "cup", "steam"] {
            for (name, palette) in [("light", light), ("dark", dark)] {
                try render(layer, palette).write(to: assets.appendingPathComponent("\(layer)-\(name).png"))
            }
        }
    }
}

import CoreGraphics

/// The Percolate mark, a stovetop percolator, behind the names the views use.
enum BrandCupMark {
    static let grid: CGFloat = 18

    static let outlineWidth: CGFloat = 1.2
    static let saucerWidth: CGFloat = 1.4
    static let steamWidth: CGFloat = 1.1

    static let cupInk = CGRect(x: 1.0, y: 2.0, width: 15.2, height: 14.0)

    static let fullInk = CGRect(x: 1.0, y: 0.2, width: 15.2, height: 15.8)

    /// The pot, narrower at the top.
    static func cup() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 4.5, y: 5.6))
        p.addQuadCurve(to: CGPoint(x: 11.5, y: 5.6), control: CGPoint(x: 8.0, y: 3.4))
        p.addLine(to: CGPoint(x: 12.7, y: 11.7))
        p.addQuadCurve(to: CGPoint(x: 11.8, y: 12.8), control: CGPoint(x: 12.9, y: 12.8))
        p.addLine(to: CGPoint(x: 4.2, y: 12.8))
        p.addQuadCurve(to: CGPoint(x: 3.3, y: 11.7), control: CGPoint(x: 3.1, y: 12.8))
        p.closeSubpath()
        return p
    }

    /// The band around the pot, punched out of the filled shape.
    static func crema() -> CGPath {
        CGPath(roundedRect: CGRect(x: 5.6, y: 9.4, width: 4.8, height: 1.2),
               cornerWidth: 0.6, cornerHeight: 0.6, transform: nil)
    }

    /// Lid, knob, spout and handle.
    static func handle() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 5.0, y: 5.2))
        p.addCurve(to: CGPoint(x: 11.0, y: 5.2),
                   control1: CGPoint(x: 5.8, y: 3.5), control2: CGPoint(x: 10.2, y: 3.5))
        p.move(to: CGPoint(x: 8.0, y: 3.4))
        p.addLine(to: CGPoint(x: 8.0, y: 2.7))
        p.move(to: CGPoint(x: 3.9, y: 8.2))
        p.addLine(to: CGPoint(x: 1.7, y: 6.0))
        p.move(to: CGPoint(x: 11.8, y: 6.6))
        p.addLine(to: CGPoint(x: 14.2, y: 6.6))
        p.addQuadCurve(to: CGPoint(x: 15.5, y: 8.0), control: CGPoint(x: 15.6, y: 6.6))
        p.addLine(to: CGPoint(x: 15.1, y: 11.0))
        return p
    }

    static func cupAndHandle() -> CGPath {
        let p = CGMutablePath()
        p.addPath(cup())
        p.addPath(handle())
        return p
    }

    /// The hotplate.
    static func saucer() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3.0, y: 15.3))
        p.addLine(to: CGPoint(x: 13.0, y: 15.3))
        return p
    }

    static func steamWisps() -> [CGPath] {
        [4.6, 11.4].map { (x: CGFloat) in
            let p = CGMutablePath()
            p.move(to: CGPoint(x: x, y: 0.8))
            p.addCurve(to: CGPoint(x: x, y: 3.2),
                       control1: CGPoint(x: x - 1.1, y: 1.6),
                       control2: CGPoint(x: x + 1.1, y: 2.2))
            return p
        }
    }
}

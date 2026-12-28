import CoreGraphics
import Foundation

/// Turns the `d` attribute of an SVG path into a CGPath, for the service icons.
/// Handles every path command, relative and absolute, including arcs and svgo's packed numbers ("1.5.5-3").
public enum SVGPath {
    public static func cgPath(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var s = Tokens(Array(d.utf8))
        var command: UInt8 = 0
        var p = CGPoint.zero, start = CGPoint.zero
        /// The last control point, for the smooth curve commands.
        var control: (cubic: CGPoint?, quad: CGPoint?) = (nil, nil)

        while true {
            if let next = s.command() {
                command = next
            } else if s.atEnd || command == 0 {
                break
            } else if command == UInt8(ascii: "M") {
                command = UInt8(ascii: "L")       // further pairs after a move are lines
            } else if command == UInt8(ascii: "m") {
                command = UInt8(ascii: "l")
            }
            let relative = command >= UInt8(ascii: "a")
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                relative ? CGPoint(x: p.x + x, y: p.y + y) : CGPoint(x: x, y: y)
            }
            var newControl: (cubic: CGPoint?, quad: CGPoint?) = (nil, nil)

            switch UInt8(ascii: "A") + (command | 0x20) - UInt8(ascii: "a") {
            case UInt8(ascii: "Z"):
                path.closeSubpath()
                p = start
                control = (nil, nil)
                command = 0                       // a number can't follow without a new command
                continue
            case UInt8(ascii: "M"):
                guard let x = s.number(), let y = s.number() else { return path }
                p = point(x, y)
                start = p
                path.move(to: p)
            case UInt8(ascii: "L"):
                guard let x = s.number(), let y = s.number() else { return path }
                p = point(x, y)
                path.addLine(to: p)
            case UInt8(ascii: "H"):
                guard let x = s.number() else { return path }
                p.x = relative ? p.x + x : x
                path.addLine(to: p)
            case UInt8(ascii: "V"):
                guard let y = s.number() else { return path }
                p.y = relative ? p.y + y : y
                path.addLine(to: p)
            case UInt8(ascii: "C"):
                guard let a = s.number(), let b = s.number(), let c = s.number(), let d = s.number(),
                      let x = s.number(), let y = s.number() else { return path }
                let c2 = point(c, d), end = point(x, y)
                path.addCurve(to: end, control1: point(a, b), control2: c2)
                newControl.cubic = c2
                p = end
            case UInt8(ascii: "S"):
                guard let c = s.number(), let d = s.number(), let x = s.number(), let y = s.number() else { return path }
                let c1 = control.cubic.map { CGPoint(x: 2 * p.x - $0.x, y: 2 * p.y - $0.y) } ?? p
                let c2 = point(c, d), end = point(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                newControl.cubic = c2
                p = end
            case UInt8(ascii: "Q"):
                guard let a = s.number(), let b = s.number(), let x = s.number(), let y = s.number() else { return path }
                let c = point(a, b), end = point(x, y)
                path.addQuadCurve(to: end, control: c)
                newControl.quad = c
                p = end
            case UInt8(ascii: "T"):
                guard let x = s.number(), let y = s.number() else { return path }
                let c = control.quad.map { CGPoint(x: 2 * p.x - $0.x, y: 2 * p.y - $0.y) } ?? p
                let end = point(x, y)
                path.addQuadCurve(to: end, control: c)
                newControl.quad = c
                p = end
            case UInt8(ascii: "A"):
                guard let rx = s.number(), let ry = s.number(), let angle = s.number(), let large = s.flag(),
                      let sweep = s.flag(), let x = s.number(), let y = s.number() else { return path }
                let end = point(x, y)
                addArc(to: path, from: p, to: end, rx: abs(rx), ry: abs(ry), degrees: angle, large: large, sweep: sweep)
                p = end
            default:
                return path
            }
            control = newControl
        }
        return path
    }

    /// SVG gives an arc by its end points; CoreGraphics wants its centre (SVG 1.1, F.6.5).
    private static func addArc(to path: CGMutablePath, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat,
                               degrees: CGFloat, large: Bool, sweep: Bool) {
        guard a != b else { return }
        guard rx > 0, ry > 0 else { path.addLine(to: b); return }
        let phi = degrees * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let scale = max(1, sqrt(x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)))   // radii too small to reach
        let rx = rx * scale, ry = ry * scale
        let above = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let below = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let k = (large == sweep ? -1 : 1) * sqrt(max(0, above / below))
        let cx1 = k * rx * y1 / ry, cy1 = -k * ry * x1 / rx
        let center = CGPoint(x: cosPhi * cx1 - sinPhi * cy1 + (a.x + b.x) / 2, y: sinPhi * cx1 + cosPhi * cy1 + (a.y + b.y) / 2)
        let from = atan2((y1 - cy1) / ry, (x1 - cx1) / rx)
        var delta = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx) - from
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }
        let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: from, delta: delta, transform: transform)
    }

    private struct Tokens {
        let bytes: [UInt8]
        var i = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipSeparators() {
            while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x2C || (0x09...0x0D).contains(bytes[i]) { i += 1 }
        }

        var atEnd: Bool {
            var copy = self
            copy.skipSeparators()
            return copy.i >= copy.bytes.count
        }

        mutating func command() -> UInt8? {
            skipSeparators()
            guard i < bytes.count, "MmLlHhVvCcSsQqTtAaZz".utf8.contains(bytes[i]) else { return nil }
            i += 1
            return bytes[i - 1]
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let from = i
            var seenDot = false, seenDigit = false
            if i < bytes.count, bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: "+") { i += 1 }
            while i < bytes.count {
                let b = bytes[i]
                if (0x30...0x39).contains(b) {
                    seenDigit = true
                } else if b == UInt8(ascii: "."), !seenDot {
                    seenDot = true
                } else if b | 0x20 == UInt8(ascii: "e"), seenDigit {
                    i += 1
                    if i < bytes.count, bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: "+") { i += 1 }
                    while i < bytes.count, (0x30...0x39).contains(bytes[i]) { i += 1 }
                    break
                } else {
                    break
                }
                i += 1
            }
            guard seenDigit, let value = Double(String(decoding: bytes[from..<i], as: UTF8.self)) else { return nil }
            return CGFloat(value)
        }

        /// An arc flag is a single 0 or 1 and may be glued to what follows ("0 012 3").
        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < bytes.count, bytes[i] == 0x30 || bytes[i] == 0x31 else { return nil }
            i += 1
            return bytes[i - 1] == 0x31
        }
    }
}

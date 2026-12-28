import CoreGraphics
import simd

/// The shape of a calendar page part-way over the rings.
///
/// The sheet hangs from the rings and is picked up at its bottom edge, bending round a wide cylinder.
/// Above `contact` it still lies on the page underneath. As `contact` travels up the page and past the
/// rings, the sheet rolls over the top and drops behind the calendar.
///
/// Coordinates are points: x right, y down from the rings, z towards the viewer.
struct PageCurl {
    let size: CGSize
    /// Where the sheet lifts off, down the middle of the page. Negative once the bend has passed the rings.
    let contact: CGFloat
    /// The cylinder it bends round.
    let radius: CGFloat
    /// The bend isn't quite level: the right-hand side leads by this angle.
    let tilt: CGFloat

    /// `contact` at equal steps through the turn, in page heights: picked up quickly, easing towards
    /// the rings, then falling away over the back.
    private static let path: [CGFloat] = [1, 0.57, 0.31, 0.16, 0.02, -0.12, -0.27, -0.49, -0.69, -1.02]
    /// `tilt` at equal steps: the right-hand corner is picked up first, the other one catches up.
    private static let tilts: [CGFloat] = [0, 0.105, 0.08, 0.052, 0.036, 0.029, 0.026, 0.02, 0.006, 0, 0]

    /// `progress` 0 is flat on the calendar, 1 is gone behind it.
    init(progress: CGFloat, size: CGSize) {
        let p = min(max(progress, 0), 1)
        self.size = size
        contact = size.height * Self.interpolate(Self.path, at: p)
        // Bending more tightly towards the end keeps the sheet inside the window as it stands up.
        radius = size.height * (0.3 - 0.09 * Self.smooth((p - 0.45) / 0.45))
        tilt = max(0, Self.interpolate(Self.tilts, at: p))
    }

    private static func smooth(_ x: CGFloat) -> CGFloat {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Catmull-Rom through evenly spaced values, starting from rest.
    private static func interpolate(_ values: [CGFloat], at p: CGFloat) -> CGFloat {
        let x = p * CGFloat(values.count - 1)
        let i = min(Int(x), values.count - 2), t = x - CGFloat(i)
        func slope(_ k: Int) -> CGFloat {
            if k == 0 { return 0 }
            if k == values.count - 1 { return values[k] - values[k - 1] }
            return (values[k + 1] - values[k - 1]) / 2
        }
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * values[i] + (t3 - 2 * t2 + t) * slope(i)
            + (3 * t2 - 2 * t3) * values[i + 1] + (t3 - t2) * slope(i + 1)
    }

    /// Once the sheet points straight away from you it stops bending and just falls.
    private static let lastAngle: CGFloat = 1.5 * .pi

    /// The sheet in cross-section, `distance` past the lift-off line: how far along the page and how far up it is.
    private func section(at distance: CGFloat) -> (along: CGFloat, up: CGFloat, angle: CGFloat) {
        guard distance > 0 else { return (distance, 0, 0) }
        let angle = min(distance / radius, Self.lastAngle)
        let straight = distance - angle * radius
        return (radius * sin(angle) + straight * cos(angle), radius * (1 - cos(angle)) + straight * sin(angle), angle)
    }

    /// Where the point (u, v) of the page is now, and how far it has turned there.
    func point(u: CGFloat, v: CGFloat) -> (position: SIMD3<Float>, angle: Float) {
        let x = u * size.width, y = v * size.height
        let nx = sin(tilt), ny = cos(tilt)                        // square to the bend, towards the loose end
        let across = (x - size.width / 2) * nx
        let distance = across + (y - contact) * ny                // how far past the lift-off line
        let here = section(at: distance)
        // The rings hold the top edge: once the bend has reached it, the sheet turns about the rings.
        let held = max(0, across - contact * ny)
        let hinge = section(at: held)
        let shift = (here.along - distance) - (hinge.along - held)
        return (SIMD3(Float(x + nx * shift), Float(y + ny * shift), Float(here.up - hinge.up)), Float(here.angle))
    }

    /// Seen from straight in front, this far away. Far enough that the sheet swells only a little as it rises.
    static func viewDistance(_ size: CGSize) -> CGFloat { size.height * 9 }
}

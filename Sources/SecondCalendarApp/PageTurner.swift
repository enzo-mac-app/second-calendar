import SwiftUI
import AppKit
import CalendarCore

/// Which month lies on the calendar, and the pages in the air above it.
///
/// Forwards, the old page is lifted off the new one. Backwards, the earlier page comes over the rings and
/// lies down on the later one. A page can set off before the one ahead of it has landed.
@MainActor
final class PageTurner: ObservableObject {
    /// The month printed on the page that lies on the calendar (the SwiftUI view under the ones in the air).
    @Published private(set) var month: YMD
    /// Where it is heading; the same as `month` when nothing moves.
    private(set) var goal: YMD

    static let forwardTime: CFTimeInterval = 0.78
    static let backwardTime: CFTimeInterval = 0.72
    /// How much of the turn is done when the figures above and the list below follow.
    private static let settlesAt = 0.92

    private struct Flight {
        let page: MTLTexture
        let goal: YMD
        let forward: Bool
        let start: CFTimeInterval
        var settled = false
        /// Frames shown since it landed.
        var rested = 0
    }

    /// The lowest first.
    private var flights: [Flight] = []
    /// Set while the page that is about to lift off still has to appear above the calendar.
    private var pending: YMD?
    private var onSettled: (() -> Void)?
    fileprivate weak var stage: FlipView?
    private var paper = PageFlipRenderer.Paper.light

    init(month: YMD) {
        self.month = month
        goal = month
    }

    /// A page is on its way back to the calendar: the one lying there isn't the month that was asked for.
    var isGoingBack: Bool { flights.contains { !$0.forward } }

    /// Turns to `target` in one go, however far away it is. `picture` draws a month's page at a given scale;
    /// `settled` is called when the page is nearly over, or at once if there is nothing to turn.
    func turn(to target: YMD, dark: Bool, picture: (YMD, CGFloat) -> CGImage?, settled: @escaping () -> Void) {
        guard target != goal else { return settled() }
        let forward = target > goal
        if flights.contains(where: { $0.forward != forward }) || flights.count == PageFlipRenderer.most { finish() }
        applyPending()
        goal = target
        onSettled = settled
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let stage, stage.window != nil, let renderer = PageFlipRenderer.shared,
              let image = picture(forward ? month : target, stage.window?.backingScaleFactor ?? 2),
              let page = renderer.texture(from: image) else {
            finish()
            return
        }
        paper = dark ? .dark : .light
        let flight = Flight(page: page, goal: target, forward: forward, start: CACurrentMediaTime())
        if forward {
            // Lifted off from under those already in the air.
            flights.insert(flight, at: 0)
            pending = target
        } else {
            flights.append(flight)
        }
        draw(at: flight.start)
        stage.run { [weak self] time in self?.step(time) }
    }

    /// Straight to `target`, with nothing in the air.
    func jump(to target: YMD) {
        goal = target
        flights = []
        pending = nil
        onSettled = nil
        stage?.clear()
        if month != target { month = target }
    }

    /// Drops whatever is still in the air and shows the month it was heading for.
    func finish() {
        flights = []
        pending = nil
        stage?.clear()
        if month != goal { withAnimation(.easeInOut(duration: 0.2)) { month = goal } }
        onSettled?()
        onSettled = nil
    }

    private func applyPending() {
        if let next = pending { month = next }
        pending = nil
    }

    private func step(_ time: CFTimeInterval) {
        // The old page has been on screen for a frame, so what's under it can change unseen.
        applyPending()
        for i in flights.indices {
            let t = progress(flights[i], at: time)
            if t >= Self.settlesAt, !flights[i].settled {
                flights[i].settled = true
                onSettled?()
            }
            if t >= 1 {
                if !flights[i].forward, flights[i].rested == 0 { month = flights[i].goal }
                flights[i].rested += 1
            }
        }
        // A page that came back stays drawn until the calendar under it surely shows the same month.
        flights.removeAll { $0.rested > ($0.forward ? 0 : 3) }
        if flights.isEmpty { stage?.clear() } else { draw(at: time) }
    }

    private func progress(_ flight: Flight, at time: CFTimeInterval) -> Double {
        min(max((time - flight.start) / (flight.forward ? Self.forwardTime : Self.backwardTime), 0), 1)
    }

    /// How far over the rings a page is after the fraction `t` of its turn. The way back is the same path,
    /// setting off gently from behind the rings.
    static func progress(_ t: Double, forward: Bool) -> Double {
        forward ? t : 1 - t * t * (3 - 2 * t) * 0.35 - t * 0.65
    }

    private func draw(at time: CFTimeInterval) {
        let sheets = flights.map { flight in
            let turned = Self.progress(progress(flight, at: time), forward: flight.forward)
            return PageFlipRenderer.Sheet(page: flight.page, curl: PageCurl(progress: turned, size: CalendarPage.size))
        }
        stage?.show(sheets, paper: paper)
    }
}

/// A clear layer above the calendar, on which the turning pages are drawn. Clicks go through it.
struct FlipStage: NSViewRepresentable {
    let turner: PageTurner
    /// The top left corner of the page, in this view.
    let pageOrigin: CGPoint

    func makeNSView(context: Context) -> FlipView {
        let view = FlipView()
        view.pageOrigin = pageOrigin
        turner.stage = view
        return view
    }

    func updateNSView(_ view: FlipView, context: Context) {
        view.pageOrigin = pageOrigin
        turner.stage = view
    }
}

final class FlipView: NSView {
    var pageOrigin = CGPoint.zero
    private let canvas = CAMetalLayer()
    private var link: CADisplayLink?
    private var onFrame: ((CFTimeInterval) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        canvas.isOpaque = false
        canvas.pixelFormat = PageFlipRenderer.pixelFormat
        canvas.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Each frame appears together with whatever SwiftUI changes in the same turn.
        canvas.presentsWithTransaction = true
        canvas.isHidden = true
        canvas.actions = ["hidden": NSNull(), "contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer = canvas
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        fit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit()
    }

    private func fit() {
        let scale = window?.backingScaleFactor ?? 2
        canvas.contentsScale = scale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if size.width > 0, size.height > 0, canvas.drawableSize != size { canvas.drawableSize = size }
    }

    func show(_ sheets: [PageFlipRenderer.Sheet], paper: PageFlipRenderer.Paper) {
        guard let renderer = PageFlipRenderer.shared, bounds.width > 0, bounds.height > 0 else { return }
        if canvas.device == nil { canvas.device = renderer.device }
        fit()
        guard let drawable = canvas.nextDrawable(), let commands = renderer.queue.makeCommandBuffer() else { return }
        renderer.draw(sheets, origin: pageOrigin, viewSize: bounds.size, paper: paper, into: drawable.texture, commands: commands)
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
        canvas.isHidden = false
    }

    /// Calls `frame` before every screen refresh until `clear`.
    func run(_ frame: @escaping (CFTimeInterval) -> Void) {
        onFrame = frame
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func clear() {
        link?.invalidate()
        link = nil
        onFrame = nil
        canvas.isHidden = true
    }

    @objc private func tick(_ link: CADisplayLink) {
        onFrame?(link.targetTimestamp)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { clear() }
    }
}

/// The page as it is drawn in the air: with the parts of the rings that lie on it, so it looks the same as on the calendar.
struct PagePicture: View {
    let content: PageContent

    var body: some View {
        CalendarPage(content: content)
            .overlay(alignment: .top) { SpiralRings().offset(y: -SpiralRings.above) }
            .clipped()
    }

    @MainActor
    static func render(_ content: PageContent, scale: CGFloat, dark: Bool) -> CGImage? {
        let renderer = ImageRenderer(content: PagePicture(content: content).environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = scale
        return renderer.cgImage
    }
}

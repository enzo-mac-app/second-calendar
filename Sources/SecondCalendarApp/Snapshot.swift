import SwiftUI
import AppKit
import Metal
import CalendarCore

/// Renders the drop-down to PNG files and quits, for docs/ui/ and to check the look without clicking the menu bar.
///
///     SecondCalendar --snapshot out.png [--day 2026-10-01] [--dark]
///     SecondCalendar --snapshot-turn folder [--day …] [--dark] [--back]    a page turning, picture by picture
///     SecondCalendar --snapshot-services out.png [--dark]                  every built-in service icon
///     SecondCalendar --window [--day …]                                    the drop-down in a window of its own, to click and record
///
/// Language etc. come from the usual settings, which can be overridden per run with
/// `-language en -primaryRegion us -popoverTab subscriptions` (UserDefaults argument domain, never saved).
/// Events and subscriptions are samples.
@MainActor
enum Snapshot {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        func value(_ name: String) -> String? {
            args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let day = value("--day").flatMap(YMD.init(iso:)) ?? YMD(date: Date())
        let dark = args.contains("--dark")
        if let out = value("--snapshot") {
            save(image(popover(day), dark: dark), to: out)
        } else if let folder = value("--snapshot-turn") {
            turn(day, dark: dark, back: args.contains("--back"), into: folder)
        } else if let out = value("--snapshot-services") {
            save(image(ServiceSheet(), dark: dark), to: out)
        } else if args.contains("--window") {
            showWindow(popover(day), dark: dark)
            return true
        } else {
            return false
        }
        exit(0)
    }

    private static var window: NSWindow?

    /// Looks like the real thing and works like it, but holds samples and doesn't take the focus.
    private static func showWindow(_ view: PopoverView, dark: Bool) {
        PageFlipRenderer.prepare()
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingController(rootView: view.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        host.sizingOptions = [.preferredContentSize]
        let panel = DemoPanel(contentViewController: host)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.title = "Second Calendar demo"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - PopoverLayout.width - 24, y: screen.maxY - 8))
        panel.orderFrontRegardless()
        window = panel
    }

    private static func popover(_ day: YMD, page: YMD? = nil) -> PopoverView {
        let samples = Samples.subscriptions(around: day)
        return PopoverView(subscriptions: SubscriptionsModel(samples: samples), fixedDay: day, page: page)
    }

    private static func image(_ view: some View, dark: Bool, scale: CGFloat = 2) -> CGImage? {
        let renderer = ImageRenderer(content: view.environment(\.isSnapshot, true).environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = scale
        return renderer.cgImage
    }

    private static func save(_ image: CGImage?, to path: String) {
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return print("snapshot failed: \(path)") }
        print("wrote \(path)")
    }

    /// The next month's page under this month's turning one (or, with `back`, this month's under the last one's).
    private static func turn(_ day: YMD, dark: Bool, back: Bool, into folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let month = day.month(offset: 0), next = month.month(offset: 1), last = month.month(offset: -1)
        guard let renderer = PageFlipRenderer(), let below = image(popover(day, page: back ? month : next), dark: dark),
              let picture = PagePicture.render(popover(day).content(back ? last : month, selected: day), scale: 2, dark: dark),
              let page = renderer.texture(from: picture) else { return print("snapshot failed: no Metal") }
        let steps = 18
        for i in 0...steps {
            let progress = PageTurner.progress(Double(i) / Double(steps), forward: !back)
            let sheet = PageFlipRenderer.Sheet(page: page, curl: PageCurl(progress: progress, size: CalendarPage.size))
            guard let above = air([sheet], renderer: renderer, dark: dark),
                  let context = CGContext(data: nil, width: below.width, height: below.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return print("snapshot failed") }
            context.draw(below, in: CGRect(x: 0, y: 0, width: below.width, height: below.height))
            context.draw(above, in: CGRect(x: 0, y: below.height - above.height, width: above.width, height: above.height))
            save(context.makeImage(), to: String(format: "%@/%02d.png", folder, i))
        }
    }

    private static func air(_ sheets: [PageFlipRenderer.Sheet], renderer: PageFlipRenderer, dark: Bool) -> CGImage? {
        let stage = PopoverLayout.stage
        let w = Int(stage.width * 2), h = Int(stage.height * 2)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: PageFlipRenderer.pixelFormat, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let target = renderer.device.makeTexture(descriptor: d), let commands = renderer.queue.makeCommandBuffer() else { return nil }
        renderer.draw(sheets, origin: PopoverLayout.pageOrigin, viewSize: stage, paper: dark ? .dark : .light, into: target, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { return nil }
        target.getBytes(data, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return context.makeImage()
    }
}

/// Borderless windows don't take typing otherwise.
private final class DemoPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Every icon at the size it has on the calendar and larger, to check that all of them sit well on their tile.
private struct ServiceSheet: View {
    var body: some View {
        let all = ServiceCatalog.all, columns = 12
        VStack(spacing: 14) {
            ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { start in
                HStack(spacing: 10) {
                    ForEach(all[start..<min(start + columns, all.count)]) { service in
                        VStack(spacing: 4) {
                            HStack(alignment: .bottom, spacing: 5) {
                                ServiceTile(service, size: 46)
                                ServiceTile(service, size: 26)
                            }
                            Text(service.id).font(.system(size: 9)).foregroundStyle(Theme.inkSoft)
                        }
                        .frame(width: 84)
                    }
                    if all.count - start < columns { Spacer(minLength: 0) }
                }
                .frame(width: CGFloat(columns) * 94, alignment: .leading)
            }
        }
        .padding(20)
        .background(Theme.paper)
    }
}

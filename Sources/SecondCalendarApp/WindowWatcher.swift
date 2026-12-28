import AppKit
import SwiftUI

/// Says when the window it is in comes up and when it is gone again.
///
/// The drop-down can't go by `onAppear` and `onDisappear`: on macOS 27 the first runs only the first time it opens,
/// and the second never.
struct WindowWatcher: NSViewRepresentable {
    let opened: () -> Void
    let closed: () -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView() }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.opened = opened
        view.closed = closed
    }

    final class WatcherView: NSView {
        fileprivate var opened: () -> Void = {}
        fileprivate var closed: () -> Void = {}
        private var isUp = false
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            // Not when it stops being the key window: it is still fading out then.
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.look() }
                }
            }
        }

        private func look() {
            let up = window?.isVisible ?? false
            guard up != isUp else { return }
            isUp = up
            if up { opened() } else { closed() }
        }
    }
}

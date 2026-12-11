import AppKit
import SwiftUI

extension View {
    /// Apply to a scroll view's content: its scroll bar floats over the content instead of taking
    /// width from it. With a mouse attached, macOS otherwise shows a wide bar as soon as the
    /// content overflows, so expanding a row would narrow and rewrap the whole popover.
    func overlayScroller() -> some View {
        background(OverlayScroller().accessibilityHidden(true))
    }
}

private struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollerStyleView { ScrollerStyleView() }

    func updateNSView(_ view: ScrollerStyleView, context: Context) { view.apply() }

    final class ScrollerStyleView: NSView {
        private var observation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = nil
            guard window != nil, let scrollView = enclosingScrollView else { return }
            apply()
            // AppKit resets the style when a mouse is attached or the system setting changes.
            observation = scrollView.observe(\.scrollerStyle) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }

        func apply() {
            guard let scrollView = enclosingScrollView, scrollView.scrollerStyle != .overlay else { return }
            scrollView.scrollerStyle = .overlay
        }
    }
}

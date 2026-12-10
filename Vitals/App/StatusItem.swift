import AppKit

/// The menu bar item that `MenuBarExtra` creates.
enum StatusItem {
    /// Opens the popover as a click on the icon does. A click on an open popover closes it, so
    /// call this only while it is closed.
    static func openPopover() {
        if let button = NSApp.windows.lazy.compactMap({ statusButton(in: $0.contentView) }).first {
            button.performClick(nil)
        } else {
            print("Vitals found no status item to open.")
        }
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
    }
}

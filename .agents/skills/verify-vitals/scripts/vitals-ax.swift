// Reads and drives a running Vitals copy from outside, for verification. Compiled by vitals.sh
// into build/verify/bin/vitals-ax; call it through `vitals.sh`, not directly.
//
// The popover's contents are not in the accessibility tree, so it is read from screenshots. The
// menu bar item and the details window are: their labels are read and pressed here, which needs
// no cursor. `click` is the only command that moves the real cursor.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func attr(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func text(_ element: AXUIElement, _ name: String) -> String? {
    guard let value = attr(element, name) else { return nil }
    if let string = value as? String { return string.isEmpty ? nil : string }
    if let number = value as? NSNumber { return number.stringValue }
    return nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    (attr(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

/// What names an element. A button without any name goes by its subrole, such as a window's `AXCloseButton`.
func labels(_ element: AXUIElement) -> [String] {
    let names = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute]
        .compactMap { text(element, $0) }
    guard names.isEmpty, text(element, kAXRoleAttribute) == kAXButtonRole else { return names }
    return [text(element, kAXSubroleAttribute)].compactMap { $0 }
}

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return (names as? [String]) ?? []
}

/// The menu bar item of `pid`, from its own extras menu bar, so another Vitals copy is never touched.
func statusItem(_ pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    guard let bar = attr(app, "AXExtrasMenuBar") else { return nil }
    return children(bar as! AXUIElement).first
}

struct Window {
    let id: Int
    let pid: pid_t
    let owner: String
    let layer: Int
    let bounds: CGRect
    let name: String

    /// The popover is the only window Vitals puts at layer 101; the details window is a normal one.
    var kind: String { layer == 101 ? "popover" : layer == 0 ? "window" : "layer\(layer)" }
}

/// On-screen windows, frontmost first.
func onScreenWindows() -> [Window] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { info in
        guard let id = info[kCGWindowNumber as String] as? Int,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let boundsInfo = info[kCGWindowBounds as String],
              let bounds = CGRect(dictionaryRepresentation: boundsInfo as! CFDictionary) else { return nil }
        return Window(id: id, pid: pid, owner: info[kCGWindowOwnerName as String] as? String ?? "",
                      layer: info[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds,
                      name: info[kCGWindowName as String] as? String ?? "")
    }
}

func screenIsLocked() -> Bool {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
    return session["CGSSessionScreenIsLocked"] as? Bool ?? false
}

func dump(_ element: AXUIElement, depth: Int = 0) {
    guard depth < 60 else { return }
    let role = text(element, kAXRoleAttribute) ?? "?"
    let parts = labels(element)
    let pressable = actions(element).contains(kAXPressAction) ? " [press]" : ""
    print(String(repeating: "  ", count: depth) + role + (parts.isEmpty ? "" : ": " + parts.joined(separator: " | ")) + pressable)
    for child in children(element) { dump(child, depth: depth + 1) }
}

func find(_ label: String, in element: AXUIElement) -> AXUIElement? {
    if labels(element).contains(label), actions(element).contains(kAXPressAction) { return element }
    for child in children(element) {
        if let found = find(label, in: child) { return found }
    }
    return nil
}

func pid(_ argument: String?) -> pid_t {
    guard let argument, let value = pid_t(argument), value > 0 else { fail("Needs a pid.", code: 64) }
    return value
}

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()

switch command {
case "env":
    print("screen_locked=\(screenIsLocked())")
    print("accessibility=\(AXIsProcessTrusted())")
    print("screen_capture=\(CGPreflightScreenCaptureAccess())")

case "status":
    let target = pid(arguments.first)
    guard let item = statusItem(target) else { fail("No menu bar item for pid \(target).") }
    print(text(item, kAXTitleAttribute) ?? "")

case "toggle":
    let target = pid(arguments.first)
    guard let item = statusItem(target) else { fail("No menu bar item for pid \(target).") }
    let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
    guard result == .success else { fail("Pressing the menu bar item failed: AX error \(result.rawValue).") }

case "windows":
    let target = pid(arguments.first)
    for window in onScreenWindows() where window.pid == target {
        let b = window.bounds
        print("\(window.id) \(window.kind) \(Int(b.minX)) \(Int(b.minY)) \(Int(b.width)) \(Int(b.height)) \(window.name)")
    }

case "tree":
    let target = pid(arguments.first)
    let app = AXUIElementCreateApplication(target)
    let windows = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    if windows.isEmpty { fail("No window in the accessibility tree. The popover is never in it; open the details window.") }
    for window in windows { dump(window) }

case "press":
    // press <pid> <label> [label...]: presses each in turn, so a pop-up and its item go in one call.
    let target = pid(arguments.first)
    guard arguments.count >= 2 else { fail("Usage: press <pid> <label> [label...]", code: 64) }
    let app = AXUIElementCreateApplication(target)
    for (index, label) in arguments.dropFirst().enumerated() {
        if index > 0 { usleep(500_000) }
        let windows = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        guard let element = windows.lazy.compactMap({ find(label, in: $0) }).first else {
            fail("No pressable element labelled \"\(label)\" in pid \(target)'s windows. Run tree to see the labels.")
        }
        let role = text(element, kAXRoleAttribute) ?? "?"  // read first: pressing can remove the element
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard result == .success else { fail("Pressing \"\(label)\" failed: AX error \(result.rawValue).") }
        print("pressed \(role): \(label)")
    }

case "type":
    // type <pid> <text>: replaces the text of the first text field in pid's windows (the search field).
    let target = pid(arguments.first)
    guard arguments.count >= 2 else { fail("Usage: type <pid> <text>", code: 64) }
    func field(in element: AXUIElement) -> AXUIElement? {
        if text(element, kAXRoleAttribute) == kAXTextFieldRole { return element }
        return children(element).lazy.compactMap(field(in:)).first
    }
    let app = AXUIElementCreateApplication(target)
    let windows = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    guard let element = windows.lazy.compactMap(field(in:)).first else { fail("No text field in pid \(target)'s windows.") }
    AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    let result = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, arguments[1] as CFString)
    guard result == .success else { fail("Typing failed: AX error \(result.rawValue).") }
    print("typed into the text field: \(arguments[1])")

case "click", "menu":
    // click <pid> <window id> <x> <y>
    // menu <pid> <window id> <x> <y> [item]: holds the mouse down on a menu button, lists the menu's
    // items (a checkmark is "on"), presses `item` if given, else closes the menu with Escape.
    // x and y are points from the window's top left; a negative value counts from the right or bottom.
    let target = pid(arguments.first)
    guard arguments.count >= 4, let id = Int(arguments[1]), let x = Double(arguments[2]), let y = Double(arguments[3]) else {
        fail("Usage: \(command) <pid> <window id> <x> <y>\(command == "menu" ? " [item]" : "")", code: 64)
    }
    let item = command == "menu" && arguments.count >= 5 ? arguments[4] : nil
    if item == "Launch at Login" {
        fail("Not pressing Launch at Login: in a Debug build it registers the build folder's app as a login item.")
    }
    guard !screenIsLocked() else { fail("The screen is locked; a click would reach the login window.") }
    let windows = onScreenWindows()
    guard let window = windows.first(where: { $0.id == id && $0.pid == target }) else {
        fail("Window \(id) of pid \(target) is not on screen.")
    }
    let b = window.bounds
    let point = CGPoint(x: x < 0 ? b.maxX + x : b.minX + x, y: y < 0 ? b.maxY + y : b.minY + y)
    guard b.contains(point) else { fail("(\(x), \(y)) is outside window \(id) (\(b.size)).") }
    // Window Server owns transparent full-screen overlays; any other window on top would get the click.
    let top = windows.first { $0.owner != "Window Server" && $0.bounds.contains(point) }
    guard top?.id == id else {
        fail("Another window (\(top?.owner ?? "?"), layer \(top?.layer ?? 0)) covers that point; not clicking.")
    }
    func post(_ type: CGEventType) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(60_000)
    }
    let saved = CGEvent(source: nil)?.location
    defer { if let saved { CGWarpMouseCursorPosition(saved) } }
    if command == "click" {
        post(.leftMouseDown)
        post(.leftMouseUp)
        print("clicked window \(id) at (\(Int(point.x - b.minX)), \(Int(point.y - b.minY))) of \(Int(b.width))x\(Int(b.height))")
        break
    }
    // A pull-down menu opens on mouse down. Releasing the button over an item would choose it, so the
    // menu is read and closed while the button is held, and released only once the menu is gone.
    post(.leftMouseDown)
    usleep(600_000)
    var items: [AXUIElement] = []
    func collect(_ element: AXUIElement, depth: Int = 0) {
        guard depth < 30 else { return }
        if text(element, kAXRoleAttribute) == kAXMenuItemRole { items.append(element) }
        children(element).forEach { collect($0, depth: depth + 1) }
    }
    let app = AXUIElementCreateApplication(target)
    for child in children(app) where text(child, kAXRoleAttribute) != kAXMenuBarRole { collect(child) }
    var seen = Set<String>()
    var chosen: AXUIElement?
    for element in items {
        guard let title = text(element, kAXTitleAttribute), seen.insert(title).inserted else { continue }
        let mark = text(element, "AXMenuItemMarkChar") ?? ""
        let enabled = (attr(element, kAXEnabledAttribute) as? Bool) ?? false
        print("item: \(title)\(mark.isEmpty ? "" : " [\(mark)]")\(enabled ? "" : " (disabled)")")
        if title == item { chosen = element }
    }
    if items.isEmpty { print("no menu opened at that point") }
    if let item {
        if let chosen {
            let result = AXUIElementPerformAction(chosen, kAXPressAction as CFString)
            print(result == .success ? "pressed menu item: \(item)" : "pressing \(item) failed: AX error \(result.rawValue)")
        } else {
            print("no menu item \(item)")
        }
    }
    if chosen == nil, !items.isEmpty {
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)!.post(tap: .cghidEventTap)  // Escape
            usleep(50_000)
        }
    }
    usleep(300_000)
    post(.leftMouseUp)

default:
    print("""
        Usage: vitals-ax env | status <pid> | toggle <pid> | windows <pid> | tree <pid>
                         | press <pid> <label>... | type <pid> <text> | click <pid> <window id> <x> <y>
                         | menu <pid> <window id> <x> <y> [item]
        """)
    exit(command == "help" ? 0 : 64)
}

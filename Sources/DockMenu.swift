import AppKit

// The hidden macOS Dock still knows every app's context menu (New Window, recent files, window list…).
// With Accessibility permission the panel opens that menu, copies its entries and closes it again;
// choosing an entry opens it once more and clicks it. The Dock's own menu flashes briefly.

private func dockItem(for appURL: URL) -> AXUIElement? {
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
    let ax = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.3)
    return axChildren(ax).flatMap { axChildren($0) }.first {
        (axValue($0, "AXURL") as? URL)?.standardizedFileURL.path == appURL.standardizedFileURL.path
    }
}

private func withDockMenu(_ item: AXUIElement, attempts: Int = 12, _ body: @escaping (AXUIElement?) -> Void) {
    func wait(_ left: Int) {
        if let menu = axChildren(item).first(where: { axValue($0, "AXRole") as? String == "AXMenu" }), !axChildren(menu).isEmpty {
            body(menu)
        } else if left > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { wait(left - 1) }
        } else {
            body(nil)
        }
    }
    AXUIElementPerformAction(item, "AXShowMenu" as CFString)
    wait(attempts)
}

/// The Dock menu's entries, with empty titles for separators. Submenus (like "Options") are left out.
func dockMenuEntries(for appURL: URL, _ done: @escaping ([MenuEntry]) -> Void) {
    guard AXIsProcessTrusted(), let item = dockItem(for: appURL) else { return done([]) }
    withDockMenu(item) { menu in
        guard let menu = menu else { return done([]) }
        var entries: [MenuEntry] = []
        for (index, child) in axChildren(menu).enumerated() {
            let title = axValue(child, "AXTitle") as? String ?? ""
            if title.isEmpty {
                if let last = entries.last, !last.title.isEmpty { entries.append(.line) }
            } else if axChildren(child).isEmpty {
                entries.append(MenuEntry(title: title) { pressDockEntry(appURL, index: index, title: title) })
            }
        }
        AXUIElementPerformAction(menu, "AXCancel" as CFString)
        done(entries)
    }
}

private func pressDockEntry(_ appURL: URL, index: Int, title: String) {
    guard let item = dockItem(for: appURL) else { return }
    withDockMenu(item) { menu in
        guard let menu = menu else { return }
        let children = axChildren(menu)
        func matches(_ e: AXUIElement) -> Bool { axValue(e, "AXTitle") as? String == title }
        // The position tells same-named entries apart; fall back to the name if the menu changed.
        if let target = index < children.count && matches(children[index]) ? children[index] : children.first(where: matches) {
            AXUIElementPerformAction(target, "AXPress" as CFString)
        } else {
            AXUIElementPerformAction(menu, "AXCancel" as CFString)
        }
    }
}

/// Number of ordinary windows an app has open.
func windowCount(_ app: NSRunningApplication) -> Int {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.1)
    return axChildren(ax, "AXWindows").filter { axValue($0, "AXSubrole") as? String == "AXStandardWindow" }.count
}

func isLoginItem(_ url: URL) -> Bool {
    let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "\"", with: "\\\"")
    var error: NSDictionary?
    let result = NSAppleScript(source: "tell application \"System Events\" to exists login item \"\(name)\"")?.executeAndReturnError(&error)
    return result?.booleanValue == true
}
func setLoginItem(_ url: URL, _ on: Bool) {
    let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "\"", with: "\\\"")
    let path = url.path.replacingOccurrences(of: "\"", with: "\\\"")
    appleScript(on ? "tell application \"System Events\" to make login item at end with properties {path:\"\(path)\", hidden:false}"
                   : "tell application \"System Events\" to delete login item \"\(name)\"")
}

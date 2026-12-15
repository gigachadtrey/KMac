import AppKit
import SwiftUI
import ScreenCaptureKit

// KDE's task manager window previews: hover an app and a card for each of its windows appears above it, with
// the window's picture, its title and a close button. Clicking a card brings that window forward.

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct WinItem: Identifiable {
    let id: Int
    let title: String
    let element: AXUIElement
    let windowID: CGWindowID?
    let minimized: Bool
}

func previewWindows(_ app: NSRunningApplication) -> [WinItem] {
    guard AXIsProcessTrusted() else { return [] }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.3)
    var items: [WinItem] = []
    for (i, w) in axChildren(ax, "AXWindows").enumerated() where axValue(w, "AXSubrole") as? String == "AXStandardWindow" {
        var id: CGWindowID = 0
        let found = _AXUIElementGetWindow(w, &id) == .success && id != 0
        items.append(WinItem(id: i, title: axValue(w, "AXTitle") as? String ?? "", element: w, windowID: found ? id : nil,
                             minimized: axValue(w, "AXMinimized") as? Bool == true))
    }
    return items
}

final class PreviewModel: ObservableObject {
    let app: NSRunningApplication
    @Published var items: [WinItem]
    @Published var images: [Int: NSImage] = [:]
    @Published var hovered: Int?
    var inside = false
    var onLeave: (() -> Void)?
    var onEmpty: (() -> Void)?

    init(app: NSRunningApplication, items: [WinItem]) { self.app = app; self.items = items }

    func load() {
        guard CGPreflightScreenCaptureAccess() else { return }
        let wanted = items.filter { !$0.minimized }.compactMap { item in item.windowID.map { (item.id, $0) } }
        _Concurrency.Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return }
            for (index, windowID) in wanted {
                guard let w = content.windows.first(where: { $0.windowID == windowID }), w.frame.width > 1, w.frame.height > 1 else { continue }
                let config = SCStreamConfiguration()
                let fit = min(440 / w.frame.width, 280 / w.frame.height)
                config.width = max(2, Int(w.frame.width * fit))
                config.height = max(2, Int(w.frame.height * fit))
                config.showsCursor = false
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config) {
                    self.images[index] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
                }
            }
        }
    }
    func open(_ item: WinItem) { raise(item.element, app); onEmpty?() }
    func close(_ item: WinItem) {
        if let button = axValue(item.element, "AXCloseButton") {
            AXUIElementPerformAction(button as! AXUIElement, "AXPress" as CFString)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self else { return }
            self.items = previewWindows(self.app)
            if self.items.isEmpty { self.onEmpty?() }
        }
    }
}

struct PreviewCard: View {
    @ObservedObject var model: PreviewModel
    let item: WinItem
    let icon: NSImage
    var body: some View {
        let on = model.hovered == item.id
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                Text(item.title.isEmpty ? (model.app.localizedName ?? "") : item.title).lineLimit(1).font(.system(size: 12.5))
                Spacer(minLength: 0)
                if on { HeaderButton(icon: "window-close", help: "Close") { model.close(item) } }
            }.frame(height: 22)
            ZStack {
                Color.black.opacity(0.35)
                if let image = model.images[item.id] {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(nsImage: icon).resizable().frame(width: 48, height: 48).opacity(item.minimized ? 0.5 : 0.8)
                }
            }
            .frame(width: 220, height: 138)
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 4).fill(cBlue.opacity(on ? 0.22 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(cBlue.opacity(on ? 0.7 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { model.open(item) }
        .onHover { model.hovered = $0 ? item.id : (model.hovered == item.id ? nil : model.hovered) }
    }
}

struct PreviewStrip: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        let icon = model.app.icon ?? NSImage()
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(model.items) { PreviewCard(model: model, item: $0, icon: icon) }
            }.padding(6)
        }
        .foregroundColor(cText)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: kWindow).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.09)))
        .onHover { model.inside = $0; if !$0 { model.onLeave?() } }
    }
}

final class PreviewPanel {
    let panel: NSPanel
    let model: PreviewModel
    init?(app: NSRunningApplication, centerX: CGFloat) {
        let items = previewWindows(app)
        if items.isEmpty { return nil }
        model = PreviewModel(app: app, items: items)
        guard let screen = NSScreen.screens.first else { return nil }
        let w = min(CGFloat(items.count) * 244 + 16, screen.frame.width - 12), h: CGFloat = 196
        let x = min(max(centerX - w / 2, screen.frame.minX + 6), screen.frame.maxX - w - 6)
        panel = NSPanel(contentRect: NSRect(x: x, y: screen.frame.minY + barHeight + 6, width: w, height: h),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: PreviewStrip(model: model).frame(width: w, height: h))
        panel.orderFrontRegardless()
        model.load()
    }
    func close() { panel.orderOut(nil) }
}

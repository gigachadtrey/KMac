import AppKit
import CoreAudio
import IOKit.ps
import Network
import SwiftUI

// Metrics and colours are copied from unkernel.dev's docked (non-floating) KDE panel.
let barHeight: CGFloat = 46
func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}
let kWindow = rgb(0x202326), kFrame = rgb(0x4c4e51), kText = rgb(0xfcfcfc), kBlue = rgb(0x3daee9)

// MARK: - Icons (Breeze paths and the same stroke icons unkernel.dev uses)

func svg(_ box: Int, _ body: String) -> NSImage {
    let s = "<svg xmlns='http://www.w3.org/2000/svg' width='\(box)' height='\(box)' viewBox='0 0 \(box) \(box)'>\(body)</svg>"
    return NSImage(data: Data(s.utf8)) ?? NSImage()
}
func filled(_ box: Int, _ d: String) -> NSImage { svg(box, "<path d='\(d)' fill='#000'/>") }
func stroked(_ body: String) -> NSImage {
    svg(24, "<g fill='none' stroke='#000' stroke-width='1.35' stroke-linecap='round' stroke-linejoin='round'>\(body)</g>")
}
let kickoffIcon = filled(22, "M7 3C6.4 3 6 3.4 6 4C6 4.5 6.4 5 7 5C7.5 5 8 4.5 8 4C8 3.4 7.8 3 7 3zM14 3L12 5L15 8L12 11L14 13L17 10L19 8L14 3zM4.5 9C3.7 9 3 9.7 3 10.5C3 11.3 3.7 12 4.5 12C5.3 12 6 11.3 6 10.5C6 9.7 5.3 9 4.5 9zM9 15C7.9 15 7 15.9 7 17C7 18.1 7.9 19 9 19C10.1 19 11 18.1 11 17C11 15.9 10.1 15 9 15z")
let arrowIcon = filled(16, "M8 4.293l-6 6 .707.707L8 5.707 13.293 11l.707-.707-6-6z")
let desktopIcon = filled(22, "M3 3L3 19L19 19L19 3L3 3zM4 4L18 4L18 18L4 18L4 4zM5 16L5 17L17 17L17 16L5 16z")
let globeIcon = stroked("<circle cx='12' cy='12' r='9'/><path d='M3 12h18M12 3c2.5 2.6 3.8 5.6 3.8 9s-1.3 6.4-3.8 9c-2.5-2.6-3.8-5.6-3.8-9S9.5 5.6 12 3Z'/>")
let speaker = "<path d='M3.5 9.5h3.5L11.5 5.5v13L7 14.5H3.5z'/>"
let soundIcon = stroked(speaker + "<path d='M15 9c1.5 1.7 1.5 4.3 0 6M18 6.5c3 3.2 3 7.8 0 11'/>")
let muteIcon = stroked(speaker + "<path d='M15 9.5l5 5M20 9.5l-5 5'/>")
func wifiIcon(_ bars: Int) -> NSImage {
    let arcs = ["<path d='M8.5 15.5a5 5 0 0 1 7 0'/>", "<path d='M5.5 12a9.2 9.2 0 0 1 13 0'/>", "<path d='M2.5 8.5a13.5 13.5 0 0 1 19 0'/>"]
    var body = "<circle cx='12' cy='18.5' r='1.4' fill='#000' stroke='none'/>"
    for (i, arc) in arcs.enumerated() { body += i < bars ? arc : "<g opacity='0.3'>\(arc)</g>" }
    return stroked(body)
}
let controlIcon = stroked("<rect x='2.5' y='4' width='19' height='7' rx='3.5'/><circle cx='17.5' cy='7.5' r='1.25' fill='#000'/><rect x='2.5' y='13' width='19' height='7' rx='3.5'/><circle cx='6.5' cy='16.5' r='1.25' fill='#000'/>")
let bellIcon = stroked("<path d='M5 17h14c-1.5-1.5-2-3-2-7a5 5 0 0 0-10 0c0 4-.5 5.500-2 7zM10 20a2 2 0 0 0 4 0M12 3v2'/>")
let bluetoothIcon = stroked("<path d='M7 8l10 8-5 4V4l5 4-10 8'/>")
func batteryIcon(_ level: Int, charging: Bool) -> NSImage {
    let w = max(1.0, 13.0 * Double(level) / 100)
    return stroked("<rect x='2.5' y='7' width='17' height='10' rx='1.5'/><path d='M21.5 10v4'/><rect x='4.5' y='9' width='\(w)' height='6' fill='#000' stroke='none'/>"
                   + (charging ? "<path d='M12 3l-2 4h4l-2 4'/>" : ""))
}

// MARK: - System state

func isMuted() -> Bool {
    var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
    var mute: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &mute) == noErr && mute == 1
}
/// Breeze's battery icon in colour: the body in the given colour, and the plug of the charging variant in green.
func batteryImage(_ step: Int, charging: Bool, body: String) -> NSImage {
    let name = String(format: "battery-%03d", step) + (charging ? "-charging" : "")
    guard let url = Bundle.main.resourceURL?.appendingPathComponent("breeze/\(name).svg"),
          var text = try? String(contentsOf: url, encoding: .utf8) else { return NSImage() }
    text = text.replacingOccurrences(of: "color:#232629", with: "color:\(body)")
    let image = NSImage(data: Data(text.utf8)) ?? NSImage()
    image.size = NSSize(width: 22, height: 22)
    return image
}

func battery() -> (Int, Bool)? {
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    for s in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
        if let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any],
           let level = d[kIOPSCurrentCapacityKey] as? Int {
            return (level, d[kIOPSIsChargingKey] as? Bool ?? false)
        }
    }
    return nil
}

// MARK: - The real Dock
// macOS only lets Apple's Dock reserve screen space. So it stays visible, shrunk to the
// panel's height, hidden behind the panel. Its old settings are saved and put back on quit.

enum RealDock {
    static let domain = "com.apple.dock" as CFString
    static let keys = ["autohide", "tilesize", "magnification", "orientation", "launchanim"]
    static let backup = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/KDEDock-dock-backup.plist")

    static func get(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, domain) }
    static func set(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain)
    }
    static func restartDock() {
        CFPreferencesAppSynchronize(domain)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
        p.waitUntilExit()
    }
    static func reserve(tileSize: Int) {
        // A backup left by a crash holds the true originals, so never overwrite it.
        if !FileManager.default.fileExists(atPath: backup.path) {
            var saved: [String: Any] = [:]
            for k in keys { if let v = get(k) { saved[k] = v } }
            (saved as NSDictionary).write(to: backup, atomically: true)
        }
        set("autohide", false); set("magnification", false); set("launchanim", false)
        set("orientation", "bottom"); set("tilesize", tileSize)
        restartDock()
    }
    static func restore() {
        guard let saved = NSDictionary(contentsOf: backup) as? [String: Any] else { return }
        for k in keys { set(k, saved[k]) }
        restartDock()
        try? FileManager.default.removeItem(at: backup)
    }
}

// MARK: - Panel view

let spectacleTaskID = "local.kde.spectacle"

struct Task {
    let id: String, name: String, icon: NSImage, url: URL?
    let app: NSRunningApplication?
}

enum Hit: Equatable { case kickoff, task(Int), folder(URL), trash, trayApp(String), net, clipboard, bluetooth, brightness, sound, battery, bell, control, arrow, clock, desktop }

let store = UserDefaults(suiteName: "local.kdepanel.settings")!

final class PanelView: NSView {
    var tasks: [Task] = []
    var order: [String] = []                    // left-to-right order of task buttons
    var pinned: [String] = [] { didSet { store.set(pinned, forKey: "pinned") } }
    var badges: [String: String] = [:]          // app path -> Dock badge text
    var trayPinned: [String] = store.stringArray(forKey: "trayPinned") ?? [] { didSet { store.set(trayPinned, forKey: "trayPinned") } }
    var launching: [String: Date] = [:]
    var windows: [pid_t: Int] = [:]
    var hover: Hit?
    var zones: [(Hit, NSRect)] = []
    var online = true
    var peeked: [NSRunningApplication] = []
    let monitor = NWPathMonitor()
    var press: (hit: Hit, at: NSPoint)?
    var dragging: String?
    var tooltip: NSPanel?
    var preview: PreviewPanel?
    var previewHide: Timer?
    var tooltipTimer: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        monitor.pathUpdateHandler = { [weak self] p in
            DispatchQueue.main.async { self?.online = p.status == .satisfied; self?.needsDisplay = true }
        }
        monitor.start(queue: .global())
        registerForDraggedTypes([.fileURL])
        if let saved = store.stringArray(forKey: "pinned") {
            pinned = saved
        } else {
            var ids = ["com.apple.finder"]
            ids += dockEntries("persistent-apps").compactMap { $0["bundle-identifier"] as? String }
            pinned = ids
            store.set(ids, forKey: "pinned")
        }
        order = pinned
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func dockEntries(_ key: String) -> [[String: Any]] {
        (RealDock.get(key) as? [[String: Any]] ?? []).compactMap { $0["tile-data"] as? [String: Any] }
    }
    var folders: [URL] {
        dockEntries("persistent-others").compactMap {
            (($0["file-data"] as? [String: Any])?["_CFURLString"] as? String).flatMap { URL(string: $0) }
        }
    }

    func refresh() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != "com.custom.kdedock"
        }
        let editor = Spectacle.shared.hasWindow
        let live = pinned + running.compactMap { $0.bundleIdentifier } + (editor ? [spectacleTaskID] : [])
        var seen = Set<String>()
        order = (order + live).filter { live.contains($0) && seen.insert($0).inserted }
        tasks = order.compactMap { id in
            if id == spectacleTaskID { return Task(id: id, name: "Spectacle", icon: Bundle.main.url(forResource: "spectacle-app", withExtension: "svg").flatMap { NSImage(contentsOf: $0) } ?? breeze("camera-photo"), url: nil, app: nil) }
            let app = running.first { $0.bundleIdentifier == id }
            guard let url = app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = app?.localizedName ?? FileManager.default.displayName(atPath: url.path)
            return Task(id: id, name: name, icon: NSWorkspace.shared.icon(forFile: url.path), url: url, app: app)
        }
        needsDisplay = true
    }

    // Notification badges are read from the real (hidden) Dock. Needs Accessibility permission.
    func refreshBadges() {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        var found: [String: String] = [:]
        for list in axChildren(AXUIElementCreateApplication(dock.processIdentifier)) {
            for item in axChildren(list) {
                if let label = axValue(item, "AXStatusLabel") as? String, let url = axValue(item, "AXURL") as? URL {
                    found[url.standardizedFileURL.path] = label
                }
            }
        }
        badges = found
    }

    func toggleTrayPin(_ id: String) {
        if let i = trayPinned.firstIndex(of: id) { trayPinned.remove(at: i) } else { trayPinned.append(id) }
        needsDisplay = true
    }

    func refreshWindowCounts() {
        guard AXIsProcessTrusted() else { return }
        var found: [pid_t: Int] = [:]
        for app in tasks.compactMap({ $0.app }) { found[app.processIdentifier] = windowCount(app) }
        windows = found
    }

    func togglePin(_ id: String) {
        if let i = pinned.firstIndex(of: id) { pinned.remove(at: i) }
        else {
            // Keep the on-screen order when pinning.
            let after = order.firstIndex(of: id) ?? order.count
            let before = order.prefix(after).filter { pinned.contains($0) }.count
            pinned.insert(id, at: min(before, pinned.count))
            if !order.contains(id) { order.append(id) }
        }
        refresh()
    }

    func tint(_ image: NSImage, _ color: NSColor, in r: NSRect) {
        let out = NSImage(size: r.size, flipped: false) { b in
            image.draw(in: b)
            color.set()
            b.fill(using: .sourceAtop)
            return true
        }
        out.draw(in: r)
    }

    override func draw(_ dirtyRect: NSRect) {
        kWindow.setFill(); bounds.fill()
        kFrame.setFill(); NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()

        zones = []
        let y = (bounds.height - barHeight) / 2
        func zone(_ hit: Hit, _ x: CGFloat, _ w: CGFloat) -> NSRect {
            let r = NSRect(x: x, y: y, width: w, height: barHeight)
            zones.append((hit, r))
            return r
        }
        func icon(_ img: NSImage, _ size: CGFloat, _ r: NSRect, _ hit: Hit) {
            tint(img, hover == hit ? kBlue : kText,
                 in: NSRect(x: r.midX - size / 2, y: r.midY - size / 2, width: size, height: size))
        }

        // Right side, laid out from the screen edge inwards.
        var x = bounds.width - 4 - 34
        icon(desktopIcon, 22, zone(.desktop, x, 34), .desktop)

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = (Prefs.shared.clock24 ? "HH:mm" : "h:mm") + (Prefs.shared.seconds ? ":ss" : "") + (Prefs.shared.clock24 ? "" : " a")
        let time = f.string(from: Date())
        f.dateFormat = "M/d/yy"
        let date = f.string(from: Date())
        func font(_ s: CGFloat) -> NSFont {
            NSFont(name: "NotoSans-Regular", size: s) ?? .monospacedDigitSystemFont(ofSize: s, weight: .regular)
        }
        let big: [NSAttributedString.Key: Any] = [.font: font(18), .foregroundColor: kText]
        let small: [NSAttributedString.Key: Any] = [.font: font(13.33), .foregroundColor: kText]
        let ts = (time as NSString).size(withAttributes: big), ds = (date as NSString).size(withAttributes: small)
        let cw = max(72, ceil(max(ts.width, ds.width)) + 12)
        x -= cw + 2
        let c = zone(.clock, x, cw)
        (time as NSString).draw(at: NSPoint(x: c.midX - ts.width / 2, y: c.midY - (Prefs.shared.showDate ? 3 : ts.height / 2)), withAttributes: big)
        if Prefs.shared.showDate { (date as NSString).draw(at: NSPoint(x: c.midX - ds.width / 2, y: c.midY - 18), withAttributes: small) }

        x -= 30; icon(controlIcon, 22, zone(.control, x, 30), .control)
        if let (level, charging) = battery() {
            let step = max(20, Int((Double(level) / 20).rounded()) * 20)
            x -= 30
            let r = zone(.battery, x, 30)
            let low = level <= 20 && !charging
            batteryImage(step, charging: charging, body: low ? "#da4453" : hover == .battery ? "#3daee9" : "#fcfcfc")
                .draw(in: NSRect(x: r.midX - 11, y: r.midY - 11, width: 22, height: 22))
        }
        x -= 30
        let bars = wifiBars()
        // With Wi-Fi off but the internet reachable (cable, tethering), show a globe.
        let wifi = bars == 0 ? "network-wireless-disconnected" : "network-wireless-\([40, 80, 100][bars - 1])"
        icon(bars == 0 && online ? globeIcon : breeze(wifi), 22, zone(.net, x, 30), .net)
        x -= 28; icon(breeze(Popups.shared.current == "tray" ? "arrow-down" : "arrow-up"), 20, zone(.arrow, x, 28), .arrow)
        x -= 30; icon(breeze("brightness-high"), 22, zone(.brightness, x, 30), .brightness)
        x -= 30; icon(breeze("network-bluetooth"), 22, zone(.bluetooth, x, 30), .bluetooth)
        x -= 30; icon(breeze("klipper-symbolic"), 22, zone(.clipboard, x, 30), .clipboard)
        x -= 30; icon(breeze(isMuted() ? "audio-volume-muted" : "audio-volume-high"), 22, zone(.sound, x, 30), .sound)
        x -= 30; icon(breeze("notifications"), 22, zone(.bell, x, 30), .bell)
        if Prefs.shared.badges && !badges.isEmpty { kBlue.setFill(); NSBezierPath(ovalIn: NSRect(x: x + 18, y: bounds.midY + 4, width: 8, height: 8)).fill() }
        for id in trayPinned.reversed() {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            x -= 28
            let r = zone(.trayApp(id), x, 28)
            if hover == .trayApp(id) { kBlue.withAlphaComponent(0.34).setFill(); r.fill(using: .sourceOver) }
            NSWorkspace.shared.icon(forFile: url.path).draw(in: NSRect(x: r.midX - 11, y: r.midY - 11, width: 22, height: 22))
        }

        // Trash and Dock folders sit just before the tray.
        x -= 6
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        let full = !((try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? []).isEmpty
        func plain(_ img: NSImage, _ hit: Hit) {
            x -= 44
            let r = zone(hit, x, 44)
            if hover == hit { kBlue.withAlphaComponent(0.34).setFill(); r.fill(using: .sourceOver) }
            img.draw(in: NSRect(x: r.midX - 18, y: r.midY - 18, width: 36, height: 36))
        }
        plain(NSImage(named: full ? NSImage.trashFullName : NSImage.trashEmptyName)!, .trash)
        for folder in folders.reversed() { plain(NSWorkspace.shared.icon(forFile: folder.path), .folder(folder)) }
        let trayStart = x - 4

        // Left side: launcher, then the icons-only task manager.
        icon(kickoffIcon, 24, zone(.kickoff, 4, 42), .kickoff)
        let start: CGFloat = 48
        let w = min(54, (trayStart - start) / CGFloat(max(1, tasks.count)))
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for (i, t) in tasks.enumerated() {
            let r = zone(.task(i), start + CGFloat(i) * w, w)
            var fill: NSColor?, line: NSColor?
            if hover == .task(i) || dragging == t.id { fill = kBlue.withAlphaComponent(0.34); line = kBlue }
            else if t.id == spectacleTaskID {
                let w = Spectacle.shared.window
                if w?.isVisible == true && w?.isKeyWindow == true { fill = kBlue.withAlphaComponent(0.45); line = kBlue.withAlphaComponent(0.9) }
                else if w?.isVisible == true { fill = kText.withAlphaComponent(0.15); line = kText.withAlphaComponent(0.33) }
                else { fill = kText.withAlphaComponent(0.08); line = fill }
            }
            else if let app = t.app {
                if app.isHidden { fill = kText.withAlphaComponent(0.08); line = fill }
                else if app.processIdentifier == front { fill = kBlue.withAlphaComponent(0.45); line = kBlue.withAlphaComponent(0.9) }
                else { fill = kText.withAlphaComponent(0.15); line = kText.withAlphaComponent(0.33) }
            }
            let cell = r.insetBy(dx: 1, dy: 0)
            if let fill = fill { fill.setFill(); cell.fill(using: .sourceOver) }
            if let line = line {
                line.setFill()
                NSRect(x: cell.minX, y: cell.maxY - 3, width: cell.width, height: 3).fill(using: .sourceOver)
            }
            let s = min(38, w - 4)
            var bounce: CGFloat = 0
            if let since = launching[t.id] { bounce = abs(sin(CGFloat(Date().timeIntervalSince(since)) * 6)) * 6 }
            t.icon.draw(in: NSRect(x: r.midX - s / 2, y: r.midY - s / 2 + bounce, width: s, height: s))
            if let app = t.app, windows[app.processIdentifier] ?? 0 > 1 {
                let dot = NSRect(x: r.midX - 5.5, y: r.minY + 0.5, width: 11, height: 11)
                NSColor.black.withAlphaComponent(0.25).setFill(); NSBezierPath(ovalIn: dot).fill()
                kBlue.setFill(); NSBezierPath(ovalIn: dot.insetBy(dx: 1, dy: 1)).fill()
                NSColor.white.setFill()
                NSRect(x: dot.midX - 3, y: dot.midY - 0.75, width: 6, height: 1.5).fill()
                NSRect(x: dot.midX - 0.75, y: dot.midY - 3, width: 1.5, height: 6).fill()
            }
            if let path = t.url?.standardizedFileURL.path, let badge = badges[path], Prefs.shared.badges, !badge.isEmpty {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 10.5), .foregroundColor: NSColor.white]
                let size = (badge as NSString).size(withAttributes: a)
                let b = NSRect(x: r.maxX - max(16, size.width + 8) - 6, y: r.minY + 5, width: max(16, size.width + 8), height: 16)
                kBlue.setFill(); NSBezierPath(roundedRect: b, xRadius: 8, yRadius: 8).fill()
                (badge as NSString).draw(at: NSPoint(x: b.midX - size.width / 2, y: b.midY - size.height / 2), withAttributes: a)
            }
        }
        drawOpenIndicator()
    }

    func drawOpenIndicator() {
        let open: Hit?
        switch Popups.shared.current {
        case "kickoff": open = .kickoff
        case "net": open = .net
        case "sound": open = .sound
        case "battery": open = .battery
        case "bluetooth": open = .bluetooth
        case "clipboard": open = .clipboard
        case "brightness": open = .brightness
        case "bell": open = .bell
        case "clock": open = .clock
        case "tray": open = .arrow
        case "control": open = .control
        default: open = nil
        }
        guard let h = open, let r = zones.first(where: { $0.0 == h })?.1 else { return }
        kBlue.setFill()
        NSRect(x: r.minX, y: bounds.height - 3, width: r.width, height: 3).fill()
    }

    // MARK: Mouse

    func hit(_ p: NSPoint) -> Hit? {
        // Screen edges count, as on Plasma: slamming the pointer into a corner or the bottom still hits.
        let q = NSPoint(x: min(max(p.x, 4), bounds.width - 5), y: bounds.midY)
        return zones.first { $0.1.contains(q) }?.0
    }
    func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }
    func screenX(_ hit: Hit) -> CGFloat {
        (window?.frame.minX ?? 0) + (zones.first { $0.0 == hit }?.1.midX ?? 0)
    }

    // MARK: Tooltips

    func hideTooltip() {
        tooltipTimer?.invalidate()
        tooltip?.orderOut(nil)
        tooltip = nil
    }
    func hidePreviewNow() {
        previewHide?.invalidate()
        preview?.close()
        preview = nil
    }
    /// Gives the pointer time to travel from the button to the previews.
    func schedulePreviewHide() {
        previewHide?.invalidate()
        guard preview != nil else { return }
        previewHide = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self = self, self.preview?.model.inside != true else { return }
            if case .task? = self.hover { return }
            self.hidePreviewNow()
        }
    }
    func showPreview(_ i: Int) -> Bool {
        guard i < tasks.count, let app = tasks[i].app else { return false }
        if preview?.model.app.processIdentifier == app.processIdentifier { previewHide?.invalidate(); return true }
        hidePreviewNow()
        guard let p = PreviewPanel(app: app, centerX: screenX(.task(i))) else { return false }
        p.model.onLeave = { [weak self] in self?.schedulePreviewHide() }
        p.model.onEmpty = { [weak self] in self?.hidePreviewNow() }
        preview = p
        return true
    }
    func tooltipText(_ h: Hit) -> (String, String) {
        switch h {
        case .task(let i) where i < tasks.count:
            let t = tasks[i]
            let windows = t.app.map { appWindows($0).map { $0.title }.filter { !$0.isEmpty } } ?? []
            return (t.name, windows.prefix(3).joined(separator: "\n"))
        case .kickoff: return ("Application Launcher", "Apps, places and power")
        case .folder(let u): return (u.lastPathComponent, "Recent files")
        case .trash: return ("Trash", "Drop files here to delete them")
        case .net: return ("Networks", wifiBars() > 0 ? "Wi-Fi connected" : online ? "Connected" : "Not connected")
        case .sound: return ("Audio Volume", isMuted() ? "Muted" : "Volume at \(Int((Audio.volume * 100).rounded()))%")
        case .brightness: return ("Brightness & Color", "")
        case .battery: return ("Power and Battery", "\(battery()?.0 ?? 0)%")
        case .control: return ("Control Center", "")
        case .bluetooth: return ("Bluetooth", "")
        case .clipboard: return ("Clipboard Contents", String((Klipper.shared.clips.first?.text ?? "Clipboard is empty").prefix(60)).replacingOccurrences(of: "\n", with: " "))
        case .bell: return ("Notifications", badges.isEmpty ? "No unread notifications" : "\(badges.count) app(s) with unread items")
        case .trayApp(let id): return (appName(id), "")
        case .arrow: return ("Show hidden icons", "")
        case .desktop: return ("Peek at Desktop", "")
        case .clock:
            return (DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none), TimeZone.current.identifier)
        default: return ("", "")
        }
    }
    func showTooltip(_ h: Hit) {
        if Popups.shared.isOpen || dragging != nil { return }
        if case .task(let i) = h, showPreview(i) { return }
        hidePreviewNow()
        let (title, sub) = tooltipText(h)
        let lines = sub.isEmpty ? [] : sub.components(separatedBy: "\n")
        let widest = ([title] + lines).map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13.33)]).width }.max() ?? 0
        let w = min(320, ceil(widest) + 24), height = CGFloat(36 + lines.count * 16 + (lines.isEmpty ? 0 : 4))
        guard let screen = NSScreen.screens.first else { return }
        let x = min(max(screenX(h) - w / 2, screen.frame.minX + 6), screen.frame.maxX - w - 6)
        let p = NSPanel(contentRect: NSRect(x: x, y: screen.frame.minY + barHeight + 6, width: w, height: height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.contentView = NSHostingView(rootView: TooltipView(title: title, subtitle: sub)
            .foregroundColor(cText).font(.system(size: 13.33))
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: kWindow).opacity(0.96)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.09))))
        p.orderFrontRegardless()
        tooltip = p
    }
    func setHover(_ h: Hit?) {
        if h == hover { return }
        hover = h
        hideTooltip()
        if h == nil { schedulePreviewHide() } else { previewHide?.invalidate() }
        if let h = h {
            tooltipTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in self?.showTooltip(h) }
        }
        needsDisplay = true
    }
    override func mouseMoved(with e: NSEvent) { setHover(hit(point(e))) }
    override func mouseExited(with e: NSEvent) { setHover(nil) }

    // MARK: Click and drag

    override func mouseDown(with e: NSEvent) {
        hideTooltip()
        hidePreviewNow()
        if e.modifierFlags.contains(.control) { return rightMouseDown(with: e) }
        if let h = hit(point(e)) { press = (h, point(e)) } else { Popups.shared.close() }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let press = press, case .task(let i) = press.hit else { return }
        let p = point(e)
        if dragging == nil, i < tasks.count, hypot(p.x - press.at.x, p.y - press.at.y) > 6 {
            dragging = tasks[i].id
            Popups.shared.close()
        }
        guard let id = dragging else { return }
        // Reorder live as the pointer crosses neighbouring buttons.
        if case .task(let j)? = hit(p), j < tasks.count, tasks[j].id != id, let from = order.firstIndex(of: id),
           let to = order.firstIndex(of: tasks[j].id) {
            order.remove(at: from)
            order.insert(id, at: to)
            refresh()
        }
    }
    override func mouseUp(with e: NSEvent) {
        defer { press = nil; dragging = nil; needsDisplay = true }
        guard let press = press else { return }
        if let id = dragging {
            if point(e).y > bounds.height + 80 {     // dragged off the panel: unpin, as on the Dock
                if pinned.contains(id) { togglePin(id) }
            } else {
                pinned = order.filter { pinned.contains($0) }
            }
            return
        }
        if hit(point(e)) == press.hit { click(press.hit) }
    }

    func open(_ url: URL) { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }

    func click(_ h: Hit) {
        let x = screenX(h)
        let pops = Popups.shared
        switch h {
        case .kickoff:
            pops.toggle("kickoff", anchorX: x, width: 650, height: 512) {
                KickoffView(pinned: self.pinned) { [weak self] in self?.togglePin($0) }
            }
        case .task(let i) where i < tasks.count:
            pops.close()
            let t = tasks[i]
            if t.id == spectacleTaskID {
                let w = Spectacle.shared.window
                Spectacle.shared.show()      // never minimizes: a second click just brings it forward
                refresh()
                return
            }
            if let app = t.app, app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier {
                app.hide()
            } else if let url = t.url {
                if t.app == nil { launching[t.id] = Date(); animateLaunch() }
                t.app?.unhide()
                open(url)   // also reopens a window if the app has none
            }
        case .folder(let u): pops.toggle("folder\(u.path)", anchorX: x, width: 340, height: 440) { FolderView(folder: u) }
        case .trash: pops.close(); NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        case .net: pops.toggle("net", anchorX: x, width: 430, height: 430) { NetworkView(online: self.online) }
        case .sound: pops.toggle("sound", anchorX: x, width: 430, height: 430) { AudioView() }
        case .battery: pops.toggle("battery", anchorX: x, width: 430, height: 430) { PowerView() }
        case .brightness: pops.toggle("brightness", anchorX: x, width: 430, height: 430) { BrightnessView() }
        case .control: pops.toggle("control", anchorX: x, width: 340, height: 330) { ControlView() }
        case .arrow:
            pops.toggle("tray", anchorX: x, width: 430, height: 430) {
                TrayView(pinned: self.trayPinned) { [weak self] in self?.toggleTrayPin($0) }
            }
        case .trayApp(let id): pops.close(); openTrayApp(id)
        case .bluetooth: pops.toggle("bluetooth", anchorX: x, width: 430, height: 430) { BluetoothView() }
        case .clipboard: Klipper.shared.toggle(anchorX: x)
        case .bell:
            refreshBadges()
            pops.toggle("bell", anchorX: x, width: 430, height: 430) { NotificationsView(badges: self.badges) }
        case .clock: pops.toggle("clock", anchorX: x, width: 540, height: 430) { CalendarView() }
        case .desktop:
            pops.close()
            if peeked.isEmpty {
                peeked = tasks.compactMap { $0.app }.filter { !$0.isHidden }
                peeked.forEach { $0.hide() }
            } else {
                peeked.forEach { $0.unhide() }
                peeked = []
            }
        default: break
        }
    }

    var bounceTimer: Timer?
    func animateLaunch() {
        if bounceTimer != nil { return }
        bounceTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self = self else { return }
            // Stop once the app has finished launching, or after 10 seconds.
            self.launching = self.launching.filter { id, since in
                Date().timeIntervalSince(since) < 10 &&
                !NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { $0.isFinishedLaunching }
            }
            self.needsDisplay = true
            if self.launching.isEmpty { timer.invalidate(); self.bounceTimer = nil }
        }
    }

    // MARK: Right-click menus

    override func rightMouseDown(with e: NSEvent) {
        hideTooltip()
        guard let h = hit(point(e)) else { return showMenu(panelMenu(), at: point(e).x) }
        var entries: [MenuEntry] = []
        if case .trayApp(let id) = h {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
            entries = [MenuEntry(title: "Unpin from System Tray", symbol: "pin.slash") { [weak self] in self?.toggleTrayPin(id) },
                       MenuEntry(title: "Open \(appName(id))", symbol: "arrow.up.forward.app") { [weak self] in
                           if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { self?.open(url) } }]
            if let app = running { entries.append(MenuEntry(title: "Quit", symbol: "xmark.circle") { app.terminate() }) }
            return showMenu(entries, at: screenX(h))
        }
        if case .task(let i) = h, i < tasks.count {
            return showTaskMenu(tasks[i], at: screenX(h))
        } else if h == .trash {
            entries = [MenuEntry(title: "Open Trash", symbol: "folder") { [weak self] in self?.click(.trash) },
                       MenuEntry(title: "Empty Trash…", symbol: "trash") { emptyTrash() }]
        } else {
            entries = panelMenu()
        }
        showMenu(entries, at: screenX(h))
    }
    func showTaskMenu(_ t: Task, at x: CGFloat) {
        if t.id == spectacleTaskID {
            return showMenu([MenuEntry(title: "Open Spectacle", symbol: "camera.viewfinder") { Spectacle.shared.show() },
                             MenuEntry(title: "Close Spectacle", symbol: "xmark.circle") { Spectacle.shared.closeEditor() }], at: x)
        }
        var own: [MenuEntry] = [MenuEntry(title: pinned.contains(t.id) ? "Unpin from Taskbar" : "Pin to Taskbar", symbol: "pin") { [weak self] in self?.togglePin(t.id) }]
        if let url = t.url {
            own.append(MenuEntry(title: "Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
            let login = isLoginItem(url)
            own.append(MenuEntry(title: login ? "Don't Open at Login" : "Open at Login", symbol: login ? "checkmark" : "person.crop.circle") { setLoginItem(url, !login) })
        }
        // Used when the Dock's menu can't be read.
        var basic: [MenuEntry] = []
        if let app = t.app {
            basic = [MenuEntry(title: app.isHidden ? "Show" : "Hide", symbol: "eye.slash") { _ = app.isHidden ? app.unhide() : app.hide() },
                     MenuEntry(title: "Quit", symbol: "xmark.circle") { app.terminate() },
                     MenuEntry(title: "Force Quit", symbol: "exclamationmark.octagon") { app.forceTerminate() }]
        } else if let url = t.url {
            basic = [MenuEntry(title: "Open", symbol: "arrow.up.forward.app") { [weak self] in self?.open(url) }]
        }
        if !AXIsProcessTrusted() {
            basic.append(MenuEntry(title: "Enable New Window and app menus…", symbol: "lock.open") { askForAccessibility() })
        }
        guard let url = t.url else { return showMenu(basic + [.line] + own, at: x) }
        dockMenuEntries(for: url) { [weak self] fromDock in
            var all = fromDock.isEmpty ? basic : fromDock
            if let last = all.last, !last.title.isEmpty { all.append(.line) }
            self?.showMenu(all + own, at: x)
        }
    }
    func panelMenu() -> [MenuEntry] {
        var e: [MenuEntry] = []
        if !AXIsProcessTrusted() {
            e.append(MenuEntry(title: "Enable badges, window lists, tray…", symbol: "lock.open") { askForAccessibility() })
            e.append(.line)
        }
        e.append(MenuEntry(title: "KDE Dock Settings…", symbol: "gearshape") { KDEDockSettings.show() })
        e.append(.line)
        e.append(MenuEntry(title: "Quit KDE Panel (restore Dock)", symbol: "power") { NSApp.terminate(nil) })
        return e
    }
    func showMenu(_ entries: [MenuEntry], at x: CGFloat) {
        Popups.shared.close()
        Popups.shared.toggle("menu", anchorX: x, width: 270, height: MenuView.height(entries)) { MenuView(entries: entries) }
    }

    // MARK: Drag and drop from Finder

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        hover = hit(convert(sender.draggingLocation, from: nil))
        needsDisplay = true
        return .generic
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { hover = nil; needsDisplay = true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { hover = nil; needsDisplay = true }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        let apps = urls.filter { $0.pathExtension == "app" }
        let target = hit(convert(sender.draggingLocation, from: nil))
        if target == .trash {
            NSWorkspace.shared.recycle(urls)   // recoverable: it goes to the Trash
        } else if !apps.isEmpty {
            for id in apps.compactMap({ Bundle(url: $0)?.bundleIdentifier }) where !pinned.contains(id) { togglePin(id) }
        } else if case .task(let i)? = target, i < tasks.count, let app = tasks[i].url {
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            return false
        }
        return true
    }
}

// MARK: - Windows of other apps (needs Accessibility permission)

func appWindows(_ app: NSRunningApplication) -> [(title: String, element: AXUIElement)] {
    guard AXIsProcessTrusted() else { return [] }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.2)
    return axChildren(ax, "AXWindows").map { (axValue($0, "AXTitle") as? String ?? "", $0) }
}
func raise(_ window: AXUIElement, _ app: NSRunningApplication) {
    AXUIElementSetAttributeValue(window, "AXMinimized" as CFString, kCFBooleanFalse)
    AXUIElementPerformAction(window, "AXRaise" as CFString)
    app.activate()
}
func emptyTrash() {
    let alert = NSAlert()
    alert.messageText = "Empty the Trash?"
    alert.informativeText = "Items in the Trash will be permanently deleted."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Empty Trash")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertSecondButtonReturn { appleScript("tell application \"Finder\" to empty trash") }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var commandKey: CommandWatcher?
    var view: PanelView!
    var signals: [DispatchSourceSignal] = []
    var tileSize = store.object(forKey: "tileSize") as? Int ?? 36
    var attempts = 0
    var locked = false

    func checkLock() {
        // Put the panel back if anything has moved it.
        if !locked, let s = NSScreen.screens.first, window.frame.origin != s.frame.origin || window.frame.width != s.frame.width { place() }
        let now = isLockRunning()
        if now == locked { return }
        locked = now
        if now {
            view.hideTooltip()
            view.hidePreviewNow()
            view.hover = nil
            Popups.shared.close()
            Spectacle.shared.closeOverlay()
            window.orderOut(nil)
        } else {
            place()
            view.refresh()
            window.orderFrontRegardless()
        }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        for s in [SIGINT, SIGTERM, SIGHUP] {   // Ctrl+C, kill, closing the Terminal tab
            signal(s, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signals.append(src)
        }

        view = PanelView(frame: .zero)
        Popups.shared.onChange = { [weak view] in view?.needsDisplay = true }
        Popups.shared.onBack = { [weak view] in view?.click(.arrow) }
        Popups.shared.onOpen = { [weak view] id in view?.click(["net": .net, "bluetooth": .bluetooth, "brightness": .brightness][id] ?? .control) }
        Prefs.shared.changed = { [weak view] in view?.needsDisplay = true }
        // Seconds need a redraw every second.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak view] _ in if Prefs.shared.seconds { view?.needsDisplay = true } }
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.title = "KDE Panel"
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        window.acceptsMouseMovedEvents = true
        window.hasShadow = false
        window.isMovable = false                    // a drag on the panel must never carry it away
        window.isMovableByWindowBackground = false
        window.contentView = view
        place()
        view.refresh()
        window.orderFrontRegardless()

        RealDock.reserve(tileSize: tileSize)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.calibrate() }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in self.view.refresh() }
        NotificationCenter.default.addObserver(forName: .spectacleWindowChanged, object: nil, queue: .main) { _ in self.view.refresh() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in self.place() }
        commandKey = CommandWatcher { if !isLockRunning() { self.view.click(.kickoff) } }
        checkLock()
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in self.checkLock() }
        Klipper.shared.onShortcut = { Klipper.shared.toggle(anchorX: NSEvent.mouseLocation.x, atPointer: true) }
        Klipper.shared.start()
        Spectacle.shared.registerHotKeys()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in self.view.refreshBadges(); self.view.refreshWindowCounts(); self.view.needsDisplay = true }
    }

    // Space the real Dock is currently reserving at the bottom of the main screen.
    var reserved: CGFloat {
        guard let s = NSScreen.screens.first else { return 0 }
        return s.visibleFrame.minY - s.frame.minY
    }

    // Resize the hidden Dock until the reserved strip matches the panel.
    func calibrate() {
        let r = reserved
        print("Dock reserves \(Int(r))pt (tilesize \(tileSize))")
        let wanted = min(128, max(16, tileSize + Int(barHeight - r)))
        if r > 0, abs(r - barHeight) > 1, wanted != tileSize, attempts < 3 {
            attempts += 1
            tileSize = wanted
            RealDock.reserve(tileSize: tileSize)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.calibrate() }
        }
        store.set(tileSize, forKey: "tileSize")
        place()
    }

    func place() {
        guard let s = NSScreen.screens.first else { return }
        // Never shorter than the reserved strip, so the real Dock can't peek out.
        window.setFrame(NSRect(x: s.frame.minX, y: s.frame.minY, width: s.frame.width,
                               height: max(barHeight, reserved)), display: true)
    }

    func applicationWillTerminate(_ n: Notification) { Spectacle.shared.finishForQuit(); RealDock.restore() }
}

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--bt" {
    exit(bluetoothHelper(Array(CommandLine.arguments.dropFirst(2))))
}

// `--render out.png` saves a picture of the panel without touching the Dock.
if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--permissions" { runPermissions() }

// Records the whole screen for a few seconds, to check recording works. Result goes to the file given.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--record-test" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let out = URL(fileURLWithPath: CommandLine.arguments[3])
    let seconds = Double(CommandLine.arguments[2]) ?? 3
    let rec = ScreenRecorder()
    func report(_ s: String) { try? s.write(toFile: out.path + ".log", atomically: true, encoding: .utf8) }
    _Concurrency.Task { @MainActor in
        do {
            try await rec.start(.screen(NSScreen.screens[0]), to: out, pointer: true, systemAudio: false, microphone: false, exclude: [])
            try await _Concurrency.Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            await rec.stop()
            report("done failure=\(rec.failure ?? "none")")
        } catch { report("error: \(error.localizedDescription)") }
        exit(0)
    }
    app.run()
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render" {
    _ = NSApplication.shared
    let v = PanelView(frame: NSRect(x: 0, y: 0, width: NSScreen.screens[0].frame.width, height: barHeight))
    v.refresh()
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

// `--popups folder` saves a picture of each popup, for checking the layout.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--popups" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    func shot<V: View>(_ name: String, _ w: CGFloat, _ h: CGFloat, _ view: V) {
        let host = NSHostingView(rootView: view.frame(width: w, height: h, alignment: .top)
            .background(Color(nsColor: kWindow)).foregroundColor(cText).font(.system(size: 13.33)).tint(cBlue))
        let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: w, height: h), styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = host
        win.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2] + "/\(name).png"))
    }
    shot("kickoff", 660, 560, KickoffView(pinned: PanelView(frame: .zero).pinned, pin: { _ in }))
    shot("net", 320, 220, NetworkView(online: true))
    shot("control", 340, 330, ControlView())
    shot("calendar", 300, 360, CalendarView())
    exit(0)
}

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()

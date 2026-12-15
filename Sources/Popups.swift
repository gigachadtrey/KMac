import AppKit
import SwiftUI
import CoreWLAN
import CoreAudio

// Popup look copied from unkernel.dev: 88% window colour over blur, 6px corners, hairline border.
let cText = Color(nsColor: kText), cBlue = Color(nsColor: kBlue), cFrame = Color(nsColor: kFrame)
let cDim = cText.opacity(0.6)

final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

final class Popups: ObservableObject {
    static let shared = Popups()
    @Published var pinned = false          // "Keep Open"
    var onChange: (() -> Void)?
    var onBack: (() -> Void)?
    var onOpen: ((String) -> Void)?        // jump to another popup
    @Published var settingsPage = false
    private var panel: KeyPanel?
    private(set) var current: String?
    private var monitors: [Any] = []

    var isOpen: Bool { panel != nil }

    /// Opens a popup above `anchorX` (screen coordinates). Asking for the open one closes it.
    func toggle<V: View>(_ id: String, anchorX: CGFloat, width: CGFloat, height: CGFloat, at point: NSPoint? = nil, @ViewBuilder _ content: () -> V) {
        let same = current == id
        close()
        if same { return }
        guard let screen = NSScreen.screens.first else { return }
        var x = min(max(anchorX - width / 2, screen.frame.minX + 6), screen.frame.maxX - width - 6)
        var y = screen.frame.minY + barHeight + 1
        var h = min(height, screen.visibleFrame.maxY - y - 6)
        if let point = point {      // open at the pointer, kept on its screen and above the panel
            let area = (NSScreen.screens.first { $0.frame.contains(point) } ?? screen).visibleFrame
            h = min(height, area.height - 12)
            x = min(max(point.x, area.minX + 6), area.maxX - width - 6)
            y = min(max(point.y - h, area.minY + 6), area.maxY - h - 6)
        }
        let p = KeyPanel(contentRect: NSRect(x: x, y: y, width: width, height: h),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let blur = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: h))
        blur.material = .hudWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 6
        blur.layer?.masksToBounds = true
        let host = NSHostingView(rootView: content()
            .frame(width: width, height: h, alignment: .top)
            .background(Color(nsColor: kWindow).opacity(0.97))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.09)))
            .foregroundColor(cText)
            .font(.system(size: 13.33))
            .tint(cBlue))
        host.frame = blur.bounds
        blur.addSubview(host)
        p.contentView = blur
        panel = p
        current = id
        p.makeKeyAndOrderFront(nil)
        onChange?()

        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.pinned != true { self?.close() }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { self?.close(); return nil }   // Escape
            return e
        } as Any)
    }

    func close() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        current = nil
        pinned = false
        settingsPage = false
        onChange?()
    }
}

// MARK: - Shared pieces

struct Row: View {
    var icon: NSImage? = nil
    var symbol: String? = nil
    let title: String
    var detail: String = ""
    var selected = false
    var followsHover = true
    let action: () -> Void
    @ObservedObject private var hover = Flag()
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon = icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                if let symbol = symbol { Image(systemName: symbol).frame(width: 18) }
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(detail).foregroundColor(cDim).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 3).fill(cBlue.opacity(hover.on && followsHover ? 0.3 : selected ? (followsHover ? 0.2 : 0.3) : 0)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(cBlue.opacity((hover.on && followsHover) || selected ? 0.6 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
    }
}
final class Flag: ObservableObject { @Published var on = false }

struct Header: View {
    let title: String
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 16)).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            cFrame.frame(height: 1)
        }
    }
}

struct TooltipView: View {
    let title: String, subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12)).foregroundColor(cDim).lineLimit(3) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Context menu

struct MenuEntry {
    var title = ""          // empty title draws a separator
    var symbol: String? = nil
    var action: () -> Void = {}
    static let line = MenuEntry()
}
struct MenuView: View {
    let entries: [MenuEntry]
    static func height(_ e: [MenuEntry]) -> CGFloat { e.reduce(8) { $0 + ($1.title.isEmpty ? 9 : 28) } }
    var body: some View {
        ScrollView {
          VStack(spacing: 0) {
            ForEach(entries.indices, id: \.self) { i in
                if entries[i].title.isEmpty { cFrame.frame(height: 1).padding(.vertical, 4) }
                else { Row(symbol: entries[i].symbol, title: entries[i].title) { Popups.shared.close(); entries[i].action() } }
            }
          }.padding(4)
        }
    }
}

// MARK: - Audio

enum Audio {
    static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static var output: AudioDeviceID {
        get {
            var d = AudioDeviceID(0), s = UInt32(4), a = address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectGetPropertyData(system, &a, 0, nil, &s, &d)
            return d
        }
        set {
            var d = newValue, a = address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectSetPropertyData(system, &a, 0, nil, 4, &d)
        }
    }
    // 'vmvc' is the volume the keyboard keys change ("virtual main volume").
    static var volume: Float {
        get {
            var v = Float32(0), s = UInt32(4), a = address(0x766d7663, kAudioDevicePropertyScopeOutput)
            AudioObjectGetPropertyData(output, &a, 0, nil, &s, &v)
            return v
        }
        set {
            var v = Float32(newValue), a = address(0x766d7663, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(output, &a, 0, nil, 4, &v)
        }
    }
    static var muted: Bool {
        get { isMuted() }
        set {
            var v: UInt32 = newValue ? 1 : 0, a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(output, &a, 0, nil, 4, &v)
        }
    }
    static var devices: [(AudioDeviceID, String)] {
        var a = address(kAudioHardwarePropertyDevices), size = UInt32(0)
        AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size)
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / 4)
        AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids)
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput), n = UInt32(0)
            AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &n)
            if n == 0 { return nil }
            var name: Unmanaged<CFString>?, s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var na = address(kAudioObjectPropertyName)
            AudioObjectGetPropertyData(id, &na, 0, nil, &s, &name)
            return name.map { (id, $0.takeRetainedValue() as String) }
        }
    }
}

final class SoundModel: ObservableObject {
    @Published var volume = Double(Audio.volume) { didSet { Audio.volume = Float(volume); if volume > 0 && muted { muted = false } } }
    @Published var muted = Audio.muted { didSet { Audio.muted = muted } }
}
struct VolumeSlider: View {
    @ObservedObject var m: SoundModel
    var body: some View {
        HStack {
            Button { m.muted.toggle() } label: { BIcon(name: m.muted ? "audio-volume-muted" : "audio-volume-high", size: 18) }.buttonStyle(.plain)
            BreezeSlider(value: m.volume) { m.volume = $0 }
            Text("\(Int((m.volume * 100).rounded()))%").frame(width: 40, alignment: .trailing)
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}

// MARK: - Network

final class WiFiModel: ObservableObject {
    let interface = CWWiFiClient.shared().interface()
    @Published var on: Bool { didSet { try? interface?.setPower(on) } }
    init() { on = CWWiFiClient.shared().interface()?.powerOn() ?? false }
}
/// 0 = not connected, 1...3 = signal strength. Signal is readable without location permission; the network name is not.
func wifiBars() -> Int {
    guard let i = CWWiFiClient.shared().interface(), i.powerOn() else { return 0 }
    let rssi = i.rssiValue()
    // Without Location permission macOS reports no signal strength even when connected;
    // an address on the Wi-Fi interface still proves it is.
    if rssi == 0 { return hasIPv4(i.interfaceName ?? "en0") ? 2 : 0 }
    return rssi > -60 ? 3 : rssi > -72 ? 2 : 1
}
func hasIPv4(_ name: String) -> Bool {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return false }
    defer { freeifaddrs(list) }
    for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
        if String(cString: p.pointee.ifa_name) == name, p.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET),
           p.pointee.ifa_flags & UInt32(IFF_UP) != 0 { return true }
    }
    return false
}
struct NetworkView: View {
    @ObservedObject var m = WiFiModel()
    @ObservedObject var saved = SavedNetworks()
    let online: Bool
    var body: some View {
        let i = m.interface
        let bars = wifiBars()
        let name = i?.ssid() ?? "Wi-Fi network"
        return Applet(title: "Networks") {
            HStack { BreezeSwitch(on: m.on) { m.on.toggle() }; Text("Enable Wi-Fi") }.padding(.leading, 4)
        } content: {
          VStack(alignment: .leading, spacing: 2) {
            Row(symbol: bars > 0 ? "wifi" : "wifi.slash", title: bars > 0 ? name : "Wi-Fi not connected",
                detail: bars > 0 ? ((i?.rssiValue() ?? 0) == 0 ? "Connected" : "Connected, \(i?.rssiValue() ?? 0) dBm") : "") {}.padding(.horizontal, 6)
            Row(symbol: "globe", title: online ? "Internet reachable" : "No internet") {}.padding(.horizontal, 6)
            cFrame.frame(height: 1).padding(.vertical, 6)
            Text("Saved networks").foregroundColor(cDim).padding(.horizontal, 12)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(saved.names, id: \.self) { n in Row(symbol: "wifi", title: n, detail: "Connect") { saved.join(n) } }
                }.padding(.horizontal, 6)
            }
            if !saved.status.isEmpty { Text(saved.status).font(.system(size: 12)).padding(.horizontal, 12) }
            Row(symbol: "plus", title: "Join a new network in macOS…") { Popups.shared.close(); openSettings("com.apple.wifi-settings-extension") }.padding(6)
          }.padding(.top, 8)
        }
    }
}

func openSettings(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!) }

func appleScript(_ source: String) {
    var error: NSDictionary?
    NSAppleScript(source: source)?.executeAndReturnError(&error)
    if let error = error { print("AppleScript failed:", error) }
}

// MARK: - Control center

struct Tile: View {
    let symbol: String, title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.system(size: 12)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct ControlView: View {
    @ObservedObject var sound = SoundModel()
    var body: some View {
        VStack(spacing: 0) {
            Header(title: "Control Center")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                tile("wifi", "Wi-Fi") { Popups.shared.onOpen?("net") }
                tile("dot.radiowaves.right", "Bluetooth") { Popups.shared.onOpen?("bluetooth") }
                tile("moon", "Focus") { openSettings("com.apple.Focus-Settings.extension") }
                tile("circle.lefthalf.filled", "Dark Mode") { appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") }
                tile("sun.max", "Display") { Popups.shared.onOpen?("brightness") }
                tile("airplayvideo", "Mirroring") { openSettings("com.apple.Displays-Settings.extension") }
                tile("camera.viewfinder", "Spectacle") { Spectacle.shared.launch() }
                tile("lock", "Sleep Screen") { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]; try? p.run() }
                tile("gearshape", "Settings") { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/System Settings.app"), configuration: .init()) }
            }.padding(10)
            VolumeSlider(m: sound)
        }
    }
    func tile(_ s: String, _ t: String, _ a: @escaping () -> Void) -> Tile { Tile(symbol: s, title: t) { Popups.shared.close(); a() } }
}

// MARK: - System tray (menu bar apps)

struct TrayItem: Identifiable { let id = UUID(); let name: String; let icon: NSImage; let element: AXUIElement }

func axValue(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func axChildren(_ e: AXUIElement, _ name: String = "AXChildren") -> [AXUIElement] { axValue(e, name) as? [AXUIElement] ?? [] }

func trayItems() -> [TrayItem] {
    let skip = ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.Spotlight", Bundle.main.bundleIdentifier ?? ""]
    return NSWorkspace.shared.runningApplications.flatMap { app -> [TrayItem] in
        if skip.contains(app.bundleIdentifier ?? "") || app.processIdentifier == getpid() { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        guard let bar = axValue(ax, "AXExtrasMenuBar") else { return [] }
        return axChildren(bar as! AXUIElement).map {
            TrayItem(name: app.localizedName ?? "App", icon: app.icon ?? NSImage(), element: $0)
        }
    }
}
func appName(_ id: String) -> String {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
}

/// Clicks the app's menu bar icon if macOS lets us, otherwise opens the app.
func openTrayApp(_ id: String) {
    if AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        if let bar = axValue(ax, "AXExtrasMenuBar"), let item = axChildren(bar as! AXUIElement).first,
           AXUIElementPerformAction(item, "AXPress" as CFString) == .success { return }
    }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Background apps, which is where menu bar apps live. Needs no permission.
func backgroundApps() -> [String] {
    NSWorkspace.shared.runningApplications.compactMap { app in
        guard app.activationPolicy == .accessory, app.processIdentifier != getpid(), let id = app.bundleIdentifier, id != "com.custom.kdedock",
              !id.hasPrefix("com.apple."), let url = app.bundleURL, url.pathExtension == "app",
              !url.path.dropLast(4).contains(".app/") else { return nil }    // skip helpers inside other apps
        return id
    }
}

final class TrayModel: ObservableObject {
    @Published var pinned: [String]
    init(_ pinned: [String]) { self.pinned = pinned }
}
struct TrayView: View {
    @ObservedObject var model: TrayModel
    let toggle: (String) -> Void
    init(pinned: [String], toggle: @escaping (String) -> Void) {
        model = TrayModel(pinned)
        self.toggle = toggle
    }
    var ids: [String] {
        var seen = Set<String>()
        return (model.pinned + backgroundApps()).filter { seen.insert($0).inserted }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Status and Notifications").font(.system(size: 17)); Spacer(); PinButton() }.padding(8).background(cHeader)
            cFrame.frame(height: 1)
            ScrollView {
                VStack(spacing: 2) {
                    if ids.isEmpty { Text("No menu bar apps are running.").foregroundColor(cDim).padding(12) }
                    ForEach(ids, id: \.self) { id in
                        HStack(spacing: 4) {
                            Row(icon: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) },
                                title: appName(id)) { Popups.shared.close(); openTrayApp(id) }
                            Button {
                                toggle(id)
                                if let i = model.pinned.firstIndex(of: id) { model.pinned.remove(at: i) } else { model.pinned.append(id) }
                            } label: {
                                Image(systemName: model.pinned.contains(id) ? "pin.fill" : "pin")
                                    .foregroundColor(model.pinned.contains(id) ? cBlue : cDim)
                                    .frame(width: 28, height: 28).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(model.pinned.contains(id) ? "Unpin from System Tray" : "Pin to System Tray")
                        }
                    }
                }.padding(6)
            }
            if !AXIsProcessTrusted() {
                Row(symbol: "lock.open", title: "Allow opening their menus…") { Popups.shared.close(); askForAccessibility() }.padding(6)
            }
        }
    }
}

func askForAccessibility() {
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
}

// MARK: - Folder stack (Downloads and friends)

struct FolderView: View {
    let folder: URL
    var files: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? []
        func added(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? .distantPast }
        return Array(all.sorted { added($0) > added($1) }.prefix(40))
    }
    var body: some View {
        VStack(spacing: 0) {
            Header(title: folder.lastPathComponent)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(files, id: \.self) { u in
                        Row(icon: NSWorkspace.shared.icon(forFile: u.path), title: u.lastPathComponent) { Popups.shared.close(); NSWorkspace.shared.open(u) }
                            .onDrag { NSItemProvider(object: u as NSURL) }
                    }
                }.padding(6)
            }
            Row(symbol: "folder", title: "Open in Finder") { Popups.shared.close(); NSWorkspace.shared.open(folder) }.padding(6)
        }
    }
}

// MARK: - Application Launcher (Kickoff)

struct LaunchApp: Identifiable {
    let url: URL, name: String, category: String
    var id: URL { url }
    var bundleID: String? { Bundle(url: url)?.bundleIdentifier }
}

// Most Mac apps declare no category, or an odd one (Terminal says "utilities", Safari "productivity"),
// so well-known apps are listed by name. Anything else falls back to what it declares.
let knownApps: [String: String] = [
    "Internet": "Google Chrome|Safari|Firefox|Arc|Messages|FaceTime|Mail|Discord|Discord Development|Sunbird|Claude|Gemini|News|Maps|iPhone Mirroring",
    "Games": "Roblox|Chess|Dawn (Feather)|Clockwise|Steam|Minecraft",
    "Graphics": "Blender|AR Filter|Photos|Preview|Freeform|Image Playground|Image Capture|Photo Booth|Flameshot|Digital Color Meter|ColorSync Utility",
    "Multimedia": "Music|TV|Podcasts|QuickTime Player|VoiceMemos|ReplayMac|Audio MIDI Setup",
    "Office": "Notes|Calendar|Contacts|Reminders|Stickies|TextEdit|Dictionary|Books|Calculator|Stocks",
    "Development": "iTerm|Terminal|Script Editor|Automator|Grapher",
    "System": "System Settings|Activity Monitor|App Store|Disk Utility|System Information|Console|Migration Assistant|Boot Camp Assistant|Time Machine|Launchpad|Mission Control|Siri|Passwords|Home|FindMy|AirPort Utility|Bluetooth File Exchange|Print Center|VoiceOver Utility|Screen Sharing",
    "Utilities": "Screenshot|Shortcuts|Font Book|Clock|Weather|Tips|Lock|KelvinXDR|MaxBrightness"
]

func appCategory(name: String, id: String, path: String, declared: String) -> String {
    for (category, names) in knownApps where names.components(separatedBy: "|").contains(name) { return category }
    let t = declared.lowercased()
    if t.contains("games") { return "Games" }
    if t.contains("developer") { return "Development" }
    if t.contains("video") || t.contains("music") || t.contains("entertainment") { return "Multimedia" }
    if t.contains("photography") || t.contains("graphics") { return "Graphics" }
    if t.contains("social") || t.contains("news") || t.contains("travel") { return "Internet" }
    if t.contains("productivity") || t.contains("business") || t.contains("finance") || t.contains("education")
        || t.contains("reference") || t.contains("book") { return "Office" }
    if t.contains("utilities") || path.contains("/Utilities/") { return "Utilities" }
    return "Other"
}

func installedApps() -> [LaunchApp] {
    let fm = FileManager.default
    var roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities"].map { URL(fileURLWithPath: $0) }
    roots.append(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))
    var found: [LaunchApp] = []
    func scan(_ dir: URL, depth: Int) {
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
            if u.pathExtension == "app" {
                let name = u.deletingPathExtension().lastPathComponent
                let info = Bundle(url: u)
                let cat = appCategory(name: name, id: info?.bundleIdentifier ?? "", path: u.path,
                                      declared: info?.infoDictionary?["LSApplicationCategoryType"] as? String ?? "")
                found.append(LaunchApp(url: u, name: name, category: cat))
            } else if depth > 0, u.hasDirectoryPath { scan(u, depth: depth - 1) }
        }
    }
    roots.forEach { scan($0, depth: $0.path.hasSuffix("Utilities") ? 0 : 1) }
    // Safari lives on a separate system volume that the folder scan does not list.
    if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
        found.append(LaunchApp(url: safari, name: "Safari", category: "Internet"))
    }
    var seen = Set<String>()
    return found.filter { seen.insert($0.name).inserted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

final class KickoffModel: ObservableObject {
    @Published var search = "" { didSet { if search != oldValue { selected = 0 } } }
    @Published var category = "Favorites" { didSet { selected = 0 } }
    @Published var places = false
    @Published var selected = 0
    @Published var scrollTarget: URL?
    private var lastMouse = NSEvent.mouseLocation

    // Only a mouse that actually moved takes the highlight, not a list scrolling underneath it.
    func hover(_ app: LaunchApp) {
        let mouse = NSEvent.mouseLocation
        if mouse == lastMouse { return }
        lastMouse = mouse
        if let i = shown.firstIndex(where: { $0.id == app.id }), i != selected { selected = i }
    }
    let apps = installedApps()
    var pinned: [String] = []
    private var monitor: Any?

    var shown: [LaunchApp] {
        if !search.isEmpty { return apps.filter { $0.name.localizedCaseInsensitiveContains(search) } }
        switch category {
        case "Favorites":
            let byID = Dictionary(apps.compactMap { a in a.bundleID.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
            return pinned.compactMap { byID[$0] }
        case "All Applications": return apps
        default: return apps.filter { $0.category == category }
        }
    }
    var isGrid: Bool { search.isEmpty && category == "Favorites" && !places }

    func openSelected() {
        let list = shown
        guard !(places && search.isEmpty), list.indices.contains(selected) else { return }
        Popups.shared.close()
        NSWorkspace.shared.openApplication(at: list[selected].url, configuration: NSWorkspace.OpenConfiguration())
    }

    // The search field would swallow the arrows, so they are caught before it sees them.
    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self, !(self.places && self.search.isEmpty) else { return e }
            let row = self.isGrid ? Prefs.shared.columns : 1
            let step: Int
            switch e.keyCode {
            case 125: step = row                                 // down
            case 126: step = -row                                // up
            case 124 where self.isGrid: step = 1                 // right
            case 123 where self.isGrid: step = -1                // left
            default: return e
            }
            let next = self.selected + step
            if self.shown.indices.contains(next) { self.selected = next; self.scrollTarget = self.shown[next].id }
            return nil
        }
    }
    deinit { if let monitor = monitor { NSEvent.removeMonitor(monitor) } }
}

struct KickoffView: View {
    @ObservedObject var m = KickoffModel()
    @ObservedObject var prefs = Prefs.shared
    let pinned: [String]
    let pin: (String) -> Void
    @FocusState private var focused: Bool

    init(pinned: [String], pin: @escaping (String) -> Void) {
        self.pinned = pinned
        self.pin = pin
        m.pinned = pinned
    }

    var shown: [LaunchApp] { m.shown }
    let categories = [("Favorites", "bookmarks"), ("All Applications", "view-list-icons"), ("Development", "applications-development"),
                      ("Games", "applications-games"), ("Graphics", "applications-graphics"), ("Internet", "applications-internet"),
                      ("Multimedia", "applications-multimedia"), ("Office", "applications-office"), ("System", "applications-system"),
                      ("Utilities", "applications-utilities"), ("Other", "applications-other")]

    func launch(_ u: URL) { Popups.shared.close(); NSWorkspace.shared.openApplication(at: u, configuration: .init()) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(String(NSFullUserName().prefix(1)).uppercased()).foregroundColor(Color(nsColor: rgb(0xd6408f)))
                    .frame(width: 30, height: 30).overlay(Circle().stroke(Color(nsColor: rgb(0xd6408f)), lineWidth: 1.5))
                Text(NSFullUserName()).font(.system(size: 15)).lineLimit(1).frame(width: 182, alignment: .leading)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundColor(cDim)
                    TextField("Search…", text: $m.search).textFieldStyle(.plain).focused($focused).onSubmit { m.openSelected() }
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(cFrame))
                Menu {
                    Picker("Favorites per row", selection: $prefs.columns) { ForEach([3, 4, 5], id: \.self) { Text("\($0)").tag($0) } }
                } label: { BIcon(name: "configure", size: 18).foregroundColor(cText).frame(width: 28, height: 28) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Configure Application Launcher…")
                PinButton()
            }
            .padding(.horizontal, 10).frame(height: 46).background(cHeader)
            cFrame.frame(height: 1)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(categories.filter { c in ["Favorites", "All Applications"].contains(c.0) || m.apps.contains { $0.category == c.0 } }, id: \.0) { c in
                        side(c.1, c.0)
                        if c.0 == "All Applications" { cFrame.frame(height: 1).padding(.vertical, 4) }
                    }
                    Spacer(minLength: 0)
                }.padding(4).frame(width: 224)
                cFrame.frame(width: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        if m.places && m.search.isEmpty { placesList }
                        else if m.isGrid { grid }
                        else { list }
                    }
                    .onChange(of: m.scrollTarget) { id in if let id = id { proxy.scrollTo(id) } }
                }.padding(5).frame(maxWidth: .infinity)
            }
            cFrame.frame(height: 1)
            HStack(spacing: 2) {
                foot("view-list-icons", "Applications", selected: !m.places) { m.places = false }
                foot("compass", "Places", selected: m.places) { m.places = true; m.search = "" }
                Spacer()
                foot("system-suspend", "Sleep") { Popups.shared.close(); appleScript("tell application \"System Events\" to sleep") }
                // These show the usual macOS confirmation before doing anything.
                foot("system-reboot", "Restart") { Popups.shared.close(); appleScript("tell application \"loginwindow\" to «event aevtrrst»") }
                foot("system-shutdown", "Shut Down") { Popups.shared.close(); appleScript("tell application \"loginwindow\" to «event aevtrsdn»") }
                Menu {
                    Button("Lock Screen") { Popups.shared.close(); let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]; try? p.run() }
                    Button("Log Out…") { Popups.shared.close(); appleScript("tell application \"loginwindow\" to «event aevtlogo»") }
                } label: {
                    HStack(spacing: 5) { BIcon(name: "system-log-out", size: 17); Text("Session"); BIcon(name: "arrow-down", size: 12) }
                        .foregroundColor(cText).padding(.horizontal, 6).frame(height: 38).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }.padding(.horizontal, 6).frame(height: 46).background(cHeader)
        }
        .onAppear { m.pinned = pinned; focused = true }
    }

    func side(_ icon: String, _ name: String) -> some View {
        let on = m.category == name && !m.places
        return Button { m.category = name; m.places = false; m.search = "" } label: {
            HStack(spacing: 14) {
                if icon.hasPrefix("applications-") {      // the category icons are coloured in Breeze
                    Image(nsImage: { let i = breeze(icon).copy() as! NSImage; i.isTemplate = false; return i }()).resizable().renderingMode(.original).frame(width: 22, height: 22)
                } else { BIcon(name: icon, size: 18).frame(width: 22) }
                Text(name).font(.system(size: 14)); Spacer() }
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 4).fill(cBlue.opacity(on ? 0.18 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(cBlue.opacity(on ? 0.7 : 0)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func foot(_ icon: String, _ t: String, selected: Bool? = nil, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 5) { BIcon(name: icon, size: 17); Text(t).fixedSize() }
                .padding(.horizontal, 6).frame(height: 46)
                .overlay(alignment: .top) { (selected == true ? cBlue : .clear).frame(height: 3) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    func isSelected(_ a: LaunchApp) -> Bool { shown.indices.contains(m.selected) && shown[m.selected].id == a.id }
    var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: prefs.columns), spacing: 4) {
            ForEach(shown) { a in
                Button { launch(a.url) } label: {
                    VStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: a.url.path)).resizable().frame(width: 40, height: 40)
                        Text(a.name).lineLimit(2).multilineTextAlignment(.center)
                    }.padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 100, alignment: .top).contentShape(Rectangle())
                    .background(RoundedRectangle(cornerRadius: 3).fill(cBlue.opacity(isSelected(a) ? 0.3 : 0)))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(cBlue.opacity(isSelected(a) ? 0.8 : 0)))
                }
                .buttonStyle(.plain)
                .onContinuousHover { _ in m.hover(a) }
                .contextMenu { pinButton(a) }
            }
        }.padding(.top, 2)
    }
    var list: some View {
        LazyVStack(spacing: 2) {
            ForEach(shown) { a in
                Row(icon: NSWorkspace.shared.icon(forFile: a.url.path), title: a.name, selected: isSelected(a), followsHover: false) { launch(a.url) }
                    .onContinuousHover { _ in m.hover(a) }
                    .contextMenu { pinButton(a) }
            }
        }
    }
    @ViewBuilder func pinButton(_ a: LaunchApp) -> some View {
        if let id = a.bundleID {
            Button(pinned.contains(id) ? "Unpin from Taskbar" : "Pin to Taskbar") { Popups.shared.close(); pin(id) }
        }
    }
    var placesList: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let places: [(String, String, URL)] = [("Home", "house", home), ("Desktop", "menubar.dock.rectangle", home.appendingPathComponent("Desktop")),
            ("Documents", "doc", home.appendingPathComponent("Documents")), ("Downloads", "arrow.down.circle", home.appendingPathComponent("Downloads")),
            ("Applications", "square.grid.2x2", URL(fileURLWithPath: "/Applications")), ("Trash", "trash", home.appendingPathComponent(".Trash"))]
        return VStack(spacing: 2) {
            ForEach(places, id: \.0) { p in
                Row(symbol: p.1, title: p.0, detail: p.2.path) { Popups.shared.close(); NSWorkspace.shared.open(p.2) }
            }
        }
    }
}

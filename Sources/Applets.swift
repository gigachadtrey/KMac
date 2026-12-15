import AppKit
import SwiftUI
import CoreAudio
import IOKit
import IOKit.pwr_mgt

// Popups modelled on screenshots of Plasma 6 (Breeze Dark): a header with a back arrow, title and
// tool buttons over a slightly lighter bar, and the body below it.

let cHeader = Color(nsColor: rgb(0x292c30))

struct BIcon: View {
    let name: String
    var size: CGFloat = 22
    var body: some View { Image(nsImage: breeze(name)).resizable().renderingMode(.template).frame(width: size, height: size) }
}

struct HeaderButton: View {
    let icon: String, help: String
    var on = false
    let action: () -> Void
    @ObservedObject private var hover = Flag()
    var body: some View {
        Button(action: action) {
            BIcon(name: icon, size: 18).frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 3).fill(cBlue.opacity(on ? 0.3 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(cBlue.opacity(on || hover.on ? 0.7 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).onHover { hover.on = $0 }
    }
}

struct PinButton: View {
    @ObservedObject var popups = Popups.shared
    var body: some View { HeaderButton(icon: "window-pin", help: "Keep Open", on: popups.pinned) { popups.pinned.toggle() } }
}

struct Applet<Extra: View, Content: View>: View {
    @ObservedObject var popups = Popups.shared
    var settings: AnyView? = nil
    let title: String
    var back = true
    var buttons: [(String, String, () -> Void)] = []
    @ViewBuilder var extra: () -> Extra        // lives in the header, under the title
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if back { HeaderButton(icon: "go-previous", help: "Back to the system tray") { Popups.shared.onBack?() } }
                    Text(title).font(.system(size: 17)).padding(.leading, back ? 2 : 6)
                    Spacer()
                    ForEach(buttons.indices, id: \.self) { i in HeaderButton(icon: buttons[i].0, help: buttons[i].1, action: buttons[i].2) }
                    if settings != nil {
                        HeaderButton(icon: "configure", help: "Configure…", on: popups.settingsPage) { popups.settingsPage.toggle() }
                    }
                    PinButton()
                }
                extra()
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(cHeader)
            cFrame.frame(height: 1)
            if popups.settingsPage, let page = settings { page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
            else { content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
        }
    }
}

struct BreezeSwitch: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? cBlue.opacity(0.55) : Color.white.opacity(0.08)).overlay(Capsule().stroke(on ? cBlue : cFrame)).frame(width: 36, height: 18)
                Circle().fill(Color(nsColor: rgb(0x2a2e32))).overlay(Circle().stroke(on ? cBlue : Color.white.opacity(0.35))).frame(width: 20, height: 20)
            }.frame(width: 36, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct BreezeSlider: View {
    let value: Double                 // 0...1
    var set: ((Double) -> Void)? = nil
    var body: some View {
        GeometryReader { g in
            let x = max(0, min(1, value)) * (g.size.width - 20)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14)).frame(height: 6)
                Capsule().fill(cBlue.opacity(0.65)).overlay(Capsule().stroke(cBlue)).frame(width: x + 10, height: 6)
                if set != nil {
                    Circle().fill(Color(nsColor: rgb(0x2a2e32))).overlay(Circle().stroke(Color.white.opacity(0.3))).frame(width: 20, height: 20).offset(x: x)
                }
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in set?(max(0, min(1, Double((d.location.x - 10) / (g.size.width - 20))))) })
        }.frame(height: 20)
    }
}

struct BreezeButton: View {
    let icon: String, title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { BIcon(name: icon, size: 16); Text(title) }
                .padding(.horizontal, 9).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(cFrame))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Tabs: View {
    let names: [String]
    let selected: Int
    let pick: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Text(names[i]).frame(maxWidth: .infinity).frame(height: 30)
                        .overlay(alignment: .bottom) { (i == selected ? cBlue : .clear).frame(height: 3) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Audio Volume

extension Audio {
    static var input: AudioDeviceID {
        var d = AudioDeviceID(0), s = UInt32(4), a = address(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectGetPropertyData(system, &a, 0, nil, &s, &d)
        return d
    }
    static var inputVolume: Float {
        get {
            var v = Float32(0), s = UInt32(4), a = address(0x766d7663, kAudioDevicePropertyScopeInput)
            AudioObjectGetPropertyData(input, &a, 0, nil, &s, &v)
            return v
        }
        set {
            var v = Float32(newValue), a = address(0x766d7663, kAudioDevicePropertyScopeInput)
            AudioObjectSetPropertyData(input, &a, 0, nil, 4, &v)
        }
    }
    static func name(_ id: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?, s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), a = address(kAudioObjectPropertyName)
        AudioObjectGetPropertyData(id, &a, 0, nil, &s, &name)
        return name.map { $0.takeRetainedValue() as String } ?? "Unknown device"
    }
}

final class AudioModel: ObservableObject {
    @Published var tab = 0
    @Published var volume = Double(Audio.volume) { didSet { Audio.volume = Float(volume); if volume > 0 && muted { muted = false } } }
    @Published var muted = Audio.muted { didSet { Audio.muted = muted } }
    @Published var mic = Double(Audio.inputVolume) { didSet { Audio.inputVolume = Float(mic) } }
    @Published var output = Audio.output { didSet { Audio.output = output } }
    @Published var choosing = false
}
struct AudioView: View {
    @ObservedObject var m = AudioModel()
    var body: some View {
        Applet(settings: AnyView(AudioSettings(m: m)), title: "Audio Volume", buttons: [("application-menu", "Choose output device", { m.choosing.toggle() })]) {
            Tabs(names: ["Devices", "Applications"], selected: m.tab) { m.tab = $0 }.padding(.bottom, -6)
        } content: {
            if m.tab == 1 {
                Text("macOS has no per-app volume.").foregroundColor(cDim).padding(30)
            } else if m.choosing {
                VStack(spacing: 2) {
                    ForEach(Audio.devices, id: \.0) { d in
                        Row(symbol: d.0 == m.output ? "largecircle.fill.circle" : "circle", title: d.1) { m.output = d.0; m.choosing = false }
                    }
                }.padding(6)
            } else {
                VStack(spacing: 10) {
                    device(Audio.name(m.output), m.muted ? "audio-volume-muted" : "audio-volume-high", m.volume, { m.volume = $0 }) { m.muted.toggle() }
                    cFrame.frame(height: 1).padding(.horizontal, 12)
                    device(Audio.name(Audio.input), "mic-on", m.mic, { m.mic = $0 }) {}
                }.padding(.top, 10)
            }
        }
    }
    func device(_ name: String, _ icon: String, _ value: Double, _ set: @escaping (Double) -> Void, mute: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).lineLimit(1)
            HStack(spacing: 8) {
                Button(action: mute) { BIcon(name: icon, size: 18) }.buttonStyle(.plain)
                BreezeSlider(value: value, set: set)
                Text("\(Int((value * 100).rounded()))%").frame(width: 40, alignment: .trailing)
            }
        }.padding(.horizontal, 12)
    }
}

// MARK: - Power & Battery

/// Battery capacity now as a share of what it held when new.
func batteryHealth() -> Int? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    if service == 0 { return nil }
    defer { IOObjectRelease(service) }
    func number(_ key: String) -> Int? { IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue() as? Int }
    guard let now = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity"), let new = number("DesignCapacity"), new > 0 else { return nil }
    return min(100, now * 100 / new)
}

/// "Manually Block Sleep and Screen Locking": a real power assertion, held while the panel runs.
final class SleepBlock: ObservableObject {
    static let shared = SleepBlock()
    private var id = IOPMAssertionID(0)
    @Published private(set) var on = false
    func toggle() {
        if on { IOPMAssertionRelease(id); on = false }
        else {
            on = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             "Blocked from the KDE panel" as CFString, &id) == kIOReturnSuccess
        }
    }
}

struct PowerView: View {
    @ObservedObject var sleep = SleepBlock.shared
    var body: some View {
        let (level, charging) = battery() ?? (0, false)
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        Applet(settings: AnyView(PowerSettings()), title: "Power & Battery") { EmptyView() } content: {
            VStack(spacing: 18) {
                row("speedometer") {
                    HStack { Text("Power Profile"); Spacer(); Text(low ? "Power Save" : "Balanced") }
                    HStack(spacing: 8) {
                        BreezeButton(icon: "battery-profile-powersave", title: "Power Save") { if !low { setLowPower(true) } }
                        BreezeButton(icon: "speedometer", title: "Balanced") { if low { setLowPower(false) } }
                        Spacer(minLength: 0)
                    }
                }
                row(charging ? "battery-100-charging" : "battery-100") {
                    HStack {
                        Text("Battery"); Spacer()
                        Text(charging ? "Charging" : level >= 100 ? "Fully Charged" : "Discharging").foregroundColor(cDim)
                        Text("\(level)%")
                    }
                    BreezeSlider(value: Double(level) / 100)
                    if let health = batteryHealth() {
                        HStack { Text("Battery Health:"); Spacer(); Text("\(health)%") }.font(.system(size: 12)).foregroundColor(cDim)
                    }
                }
                HStack(spacing: 14) {
                    BIcon(name: "system-lock-screen", size: 26).frame(width: 36)
                    BreezeSwitch(on: sleep.on) { sleep.toggle() }
                    Text("Manually Block Sleep and Screen Locking").lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
            }.padding(12)
        }
    }
    func row<C: View>(_ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            BIcon(name: icon, size: 26).frame(width: 36)
            VStack(spacing: 4) { content() }
        }
    }
}

// MARK: - Brightness & Color

/// The built-in screen's brightness, through the system's (private) DisplayServices library.
enum Brightness {
    typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (UInt32, Float) -> Int32
    static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    static var value: Double? {
        guard let f = dlsym(library, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(f, to: Get.self)(CGMainDisplayID(), &v) == 0 ? Double(v) : nil
    }
    static func set(_ v: Double) {
        guard let f = dlsym(library, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(f, to: Set.self)(CGMainDisplayID(), Float(v))
    }
}

final class BrightnessModel: ObservableObject {
    let available = Brightness.value != nil
    @Published var value = Brightness.value ?? 1 { didSet { Brightness.set(value) } }
    @Published var dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    let hasKeyLight = CoreBright.keyLight != nil
    @Published var keyLight = CoreBright.keyLight ?? 0 { didSet { CoreBright.setKeyLight(keyLight) } }
    let hasNight = CoreBright.nightLight != nil
    @Published var night = CoreBright.nightLight ?? false
    @Published var warmth = CoreBright.warmth { didSet { CoreBright.setWarmth(warmth) } }
}
struct BrightnessView: View {
    @ObservedObject var m = BrightnessModel()
    var body: some View {
        Applet(title: "Brightness & Color") { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 18) {
                row("video-display-brightness") {
                    HStack { Text("Built-in Screen"); Spacer(); Text("Brightness \(Int((m.value * 100).rounded()))%") }
                    if m.available { BreezeSlider(value: m.value) { m.value = $0 } }
                    else { Text("This screen's brightness can't be changed from here.").foregroundColor(cDim) }
                }
                if m.hasKeyLight {
                    row("input-keyboard-brightness") {
                        HStack { Text("Keyboard Backlight"); Spacer(); Text("Brightness \(Int((m.keyLight * 100).rounded()))%") }
                        BreezeSlider(value: m.keyLight) { m.keyLight = $0 }
                    }
                }
                if m.hasNight {
                    row("redshift-status-off") {
                        HStack { Text("Night Light"); Spacer(); BreezeSwitch(on: m.night) { m.night.toggle(); CoreBright.setNightLight(m.night) } }
                        if m.night { HStack { Text("Warmth"); BreezeSlider(value: m.warmth) { m.warmth = $0 } } }
                    }
                }
                row("contrast") {
                    HStack { Text("Theme"); Spacer(); Text(m.dark ? "Breeze Dark" : "Breeze") }
                    HStack {
                        BreezeSwitch(on: m.dark) {
                            m.dark.toggle()
                            appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(m.dark)")
                        }
                        Text("Dark Mode")
                        Spacer()
                    }
                }
            }.padding(12)
        }
    }
    func row<C: View>(_ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            BIcon(name: icon == "video-display-brightness" ? "brightness-high" : icon, size: 26).frame(width: 36)
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }
}

// MARK: - Bluetooth

struct BluetoothDevice: Identifiable { let name, kind, address: String; let connected: Bool; var id: String { address + name } }

final class BluetoothModel: ObservableObject {
    @Published var on = true
    @Published var devices: [BluetoothDevice] = []
    @Published var expanded: String?
    @Published var status = ""
    init() { load() }
    func run(_ args: [String], _ doing: String) {
        status = doing
        runBluetooth(args) { ok in
            self.status = ok ? "" : "That didn't work. Allow KDE Dock under Privacy & Security, Bluetooth, and check the device is nearby."
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.load() }
        }
    }
    func load() {
        // system_profiler reports Bluetooth without asking for a permission.
        DispatchQueue.global().async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            p.standardOutput = pipe
            try? p.run()
            let result = Self.parse(pipe.fileHandleForReading.readDataToEndOfFile())
            DispatchQueue.main.async { self.on = result.0; self.devices = result.1 }
        }
    }
    static func parse(_ data: Data) -> (Bool, [BluetoothDevice]) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = (json["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let controller = info["controller_properties"] as? [String: Any] else { return (false, []) }
        let on = (controller["controller_state"] as? String)?.hasSuffix("on") == true
        let devices = [("device_connected", true), ("device_not_connected", false)].flatMap { key, connected in
            (info[key] as? [[String: Any]] ?? []).flatMap { entry in
                entry.map { name, value -> BluetoothDevice in
                    let v = value as? [String: Any] ?? [:]
                    return BluetoothDevice(name: name.trimmingCharacters(in: .whitespaces), kind: v["device_minorType"] as? String ?? "Device",
                                           address: v["device_address"] as? String ?? "", connected: connected)
                }
            }
        }
        return (on, devices)
    }
}
struct BluetoothView: View {
    @ObservedObject var m = BluetoothModel()
    // Pairing a new device is only possible in macOS's own window.
    func settings() { Popups.shared.close(); openSettings("com.apple.BluetoothSettings") }
    var body: some View {
        Applet(title: "Bluetooth", buttons: [("list-add", "Pair New Device in macOS…", settings)]) {
            HStack { BreezeSwitch(on: m.on) { m.run(["power", m.on ? "0" : "1"], m.on ? "Turning Bluetooth off…" : "Turning Bluetooth on…") }; BIcon(name: "network-bluetooth", size: 16); Text("Enable Bluetooth") }.padding(.leading, 4)
        } content: {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach([("Connected", true), ("Available", false)], id: \.0) { title, connected in
                        let list = m.devices.filter { $0.connected == connected }
                        if !list.isEmpty {
                            HStack { Text(title).bold().foregroundColor(cDim); cFrame.frame(height: 1) }.padding(.top, 6)
                            ForEach(list) { d in device(d) }
                        }
                    }
                    if m.devices.isEmpty { Text("No devices").foregroundColor(cDim).padding(20) }
                    if !m.status.isEmpty { Text(m.status).font(.system(size: 12)).padding(8) }
                }.padding(.horizontal, 8)
            }
        }
    }
    func device(_ d: BluetoothDevice) -> some View {
        let t = d.kind.lowercased()
        let icon = t.contains("mouse") ? "input-mouse" : t.contains("head") ? "audio-headset" : t.contains("phone") ? "smartphone" : "network-bluetooth"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                BIcon(name: icon, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.name).lineLimit(1)
                    Text(d.kind).font(.system(size: 11.5)).foregroundColor(cDim)
                }
                Spacer()
                BreezeButton(icon: "network-connect", title: d.connected ? "Disconnect" : "Connect") { m.run([d.connected ? "disconnect" : "connect", d.address], d.connected ? "Disconnecting \(d.name)…" : "Connecting to \(d.name)…") }
                HeaderButton(icon: m.expanded == d.id ? "arrow-up" : "arrow-down", help: "Details") { m.expanded = m.expanded == d.id ? nil : d.id }
            }
            if m.expanded == d.id { Text("Address: \(d.address)").font(.system(size: 11.5)).foregroundColor(cDim).padding(.leading, 36).textSelection(.enabled) }
        }.padding(.vertical, 4)
    }
}

// MARK: - Notifications

// macOS keeps other apps' notification text private, so each card shows the unread count.
final class NoticeModel: ObservableObject { @Published var dismissed: Set<String> = [] }
struct NotificationsView: View {
    let badges: [String: String]
    @ObservedObject var m = NoticeModel()
    var body: some View {
        let shown = badges.keys.sorted().filter { !m.dismissed.contains($0) }
        Applet(settings: AnyView(NotificationSettings()), title: "Notifications", buttons: [("edit-clear-history", "Clear All Notifications", { m.dismissed = Set(badges.keys) })]) {
            HStack {
                BreezeSwitch(on: false) { Popups.shared.close(); openSettings("com.apple.Focus-Settings.extension") }
                BIcon(name: "notifications-disabled", size: 16); Text("Do not disturb")
            }.padding(.leading, 4)
        } content: {
            ScrollView {
                VStack(spacing: 8) {
                    if !AXIsProcessTrusted() {
                        Text("Showing unread counts needs Accessibility permission.").foregroundColor(cDim).padding(20)
                        BreezeButton(icon: "configure", title: "Grant permission…") { Popups.shared.close(); askForAccessibility() }
                    } else if shown.isEmpty {
                        Text("No unread notifications").foregroundColor(cDim).padding(40)
                    }
                    ForEach(shown, id: \.self) { path in card(path) }
                }.padding(10)
            }
        }
    }
    func card(_ path: String) -> some View {
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 18, height: 18)
                Text(name)
                Spacer()
                HeaderButton(icon: "window-close", help: "Close") { m.dismissed.insert(path) }
            }
            HStack(spacing: 10) {
                cFrame.frame(width: 3)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(badges[path] ?? "") unread").font(.system(size: 14))
                    HStack {
                        Spacer()
                        BreezeButton(icon: "arrow-right", title: "View") {
                            Popups.shared.close()
                            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Calendar

final class CalModel: ObservableObject {
    @Published var mode = 0                 // days, months, years
    @Published var shown = Date()
}
struct CalendarView: View {
    @ObservedObject var m = CalModel()
    let cal = Calendar(identifier: .gregorian)
    func format(_ f: String, _ d: Date) -> String {
        let x = DateFormatter()
        x.locale = Locale(identifier: "en_US")
        x.dateFormat = f
        return x.string(from: d)
    }
    func step(_ by: Int) {
        let unit: Calendar.Component = m.mode == 0 ? .month : .year
        m.shown = cal.date(byAdding: unit, value: by * (m.mode == 2 ? 12 : 1), to: m.shown)!
    }
    var body: some View {
        let year = cal.component(.year, from: m.shown)
        let title = m.mode == 0 ? format(cal.isDate(m.shown, equalTo: Date(), toGranularity: .year) ? "MMMM" : "MMMM yyyy", m.shown)
                  : m.mode == 1 ? "\(year)" : "\(year - year % 10) – \(year - year % 10 + 9)"
        Applet(settings: AnyView(ClockSettings()), title: title, back: false) {
            HStack(spacing: 2) {
                Tabs(names: ["Days", "Months", "Years"], selected: m.mode) { m.mode = $0 }
                HeaderButton(icon: "arrow-left", help: "Previous") { step(-1) }
                Button("Today") { m.shown = Date(); m.mode = 0 }.buttonStyle(.plain).padding(.horizontal, 6)
                HeaderButton(icon: "arrow-right", help: "Next") { step(1) }
            }.padding(.bottom, -6)
        } content: {
            if m.mode == 0 { days }
            else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: m.mode == 1 ? 3 : 4), spacing: 8) {
                    ForEach(0..<12, id: \.self) { i in
                        let value = m.mode == 1 ? i + 1 : year - year % 10 - 1 + i
                        Button {
                            var c = cal.dateComponents([.year, .month], from: m.shown)
                            if m.mode == 1 { c.month = value } else { c.year = value }
                            m.shown = cal.date(from: c)!
                            m.mode -= 1
                        } label: {
                            cell(m.mode == 1 ? DateFormatter().shortMonthSymbols[i] : String(value),
                                 current: m.mode == 1 ? value == cal.component(.month, from: Date()) && cal.isDate(m.shown, equalTo: Date(), toGranularity: .year)
                                                      : value == cal.component(.year, from: Date()),
                                 dim: m.mode == 2 && (i == 0 || i == 11), height: 76)
                        }.buttonStyle(.plain)
                    }
                }.padding(10)
            }
        }
    }
    var days: some View {
        let first = cal.date(from: cal.dateComponents([.year, .month], from: m.shown))!
        let start = cal.date(byAdding: .day, value: 1 - cal.component(.weekday, from: first), to: first)!
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], id: \.self) { Text($0).foregroundColor(cDim).frame(height: 36) }
            ForEach(0..<42, id: \.self) { i in
                let day = cal.date(byAdding: .day, value: i, to: start)!
                cell("\(cal.component(.day, from: day))", current: cal.isDateInToday(day),
                     dim: !cal.isDate(day, equalTo: m.shown, toGranularity: .month), height: 47)
            }
        }.padding(.horizontal, 8).padding(.top, 4)
    }
    func cell(_ text: String, current: Bool, dim: Bool, height: CGFloat) -> some View {
        Text(text).font(.system(size: 15)).foregroundColor(dim ? cText.opacity(0.35) : cText)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: 4).fill(cBlue.opacity(current ? 0.3 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(current ? cBlue : .clear))
            .contentShape(Rectangle())
    }
}

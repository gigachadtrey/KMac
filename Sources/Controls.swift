import AppKit
import SwiftUI
import CoreWLAN
import IOBluetooth

// The system controls behind the popups' switches and sliders.

/// Night Shift and the keyboard backlight, through the system's (private) CoreBrightness classes.
enum CoreBright {
    private static let loaded = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
    private static func make(_ name: String) -> NSObject? { _ = loaded; return (NSClassFromString(name) as? NSObject.Type)?.init() }
    private static let night = make("CBBlueLightClient")
    private static let keys = make("KeyboardBrightnessClient")
    private static func imp<T>(_ o: NSObject, _ sel: String, _ type: T.Type) -> (T, Selector)? {
        let s = NSSelectorFromString(sel)
        return o.responds(to: s) ? (unsafeBitCast(o.method(for: s), to: T.self), s) : nil
    }

    static var nightLight: Bool? {
        typealias F = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool
        guard let n = night, let (f, s) = imp(n, "getBlueLightStatus:", F.self) else { return nil }
        var status = [UInt8](repeating: 0, count: 64)      // the second byte is "enabled"
        return status.withUnsafeMutableBytes { f(n, s, $0.baseAddress!) } ? status[1] != 0 : nil
    }
    static func setNightLight(_ on: Bool) {
        typealias F = @convention(c) (AnyObject, Selector, Bool) -> Bool
        if let n = night, let (f, s) = imp(n, "setEnabled:", F.self) { _ = f(n, s, on) }
    }
    static var warmth: Double {
        typealias F = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool
        var v: Float = 0.5
        if let n = night, let (f, s) = imp(n, "getStrength:", F.self) { _ = f(n, s, &v) }
        return Double(v)
    }
    static func setWarmth(_ v: Double) {
        typealias F = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
        if let n = night, let (f, s) = imp(n, "setStrength:commit:", F.self) { _ = f(n, s, Float(v), true) }
    }

    private static var keyboard: UInt64? {
        let s = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let k = keys, k.responds(to: s) else { return nil }
        return (k.perform(s)?.takeRetainedValue() as? [NSNumber])?.first?.uint64Value
    }
    static var keyLight: Double? {
        typealias F = @convention(c) (AnyObject, Selector, UInt64) -> Float
        guard let k = keys, let id = keyboard, let (f, s) = imp(k, "brightnessForKeyboard:", F.self) else { return nil }
        return Double(f(k, s, id))
    }
    static func setKeyLight(_ v: Double) {
        typealias F = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        if let k = keys, let id = keyboard, let (f, s) = imp(k, "setBrightness:forKeyboard:", F.self) { _ = f(k, s, Float(v), id) }
    }
}

/// Changing the power mode needs an administrator: macOS shows its own password prompt.
func setLowPower(_ on: Bool) {
    appleScript("do shell script \"/usr/bin/pmset -a lowpowermode \(on ? 1 : 0)\" with administrator privileges")
}

func runTool(_ path: String, _ args: [String], _ done: @escaping (String) -> Void) {
    DispatchQueue.global().async {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return DispatchQueue.main.async { done(error.localizedDescription) } }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        DispatchQueue.main.async { done(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

// MARK: - Bluetooth helper
// Controlling Bluetooth needs a permission. It is done by a second copy of this program that macOS
// treats as its own app, so the prompt names KDE Dock, and a refusal can't take the panel down.

func bluetoothHelper(_ args: [String]) -> Int32 {
    let library = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)
    if args.first == "power", args.count == 2 {
        typealias F = @convention(c) (Int32) -> Void
        guard let f = dlsym(library, "IOBluetoothPreferenceSetControllerPowerState") else { return 1 }
        unsafeBitCast(f, to: F.self)(args[1] == "1" ? 1 : 0)
        Thread.sleep(forTimeInterval: 1)
        return 0
    }
    guard args.count == 2, let device = IOBluetoothDevice(addressString: args[1]) else { return 1 }
    let result = args[0] == "connect" ? device.openConnection() : device.closeConnection()
    return result == kIOReturnSuccess ? 0 : 1
}

func runBluetooth(_ args: [String], _ done: @escaping (Bool) -> Void) {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") {
        _ = unsafeBitCast(f, to: Disclaim.self)(&attributes, 1)
    }
    let path = Bundle.main.executablePath!
    let argv: [UnsafeMutablePointer<CChar>?] = ([path, "--bt"] + args).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    guard posix_spawn(&pid, path, nil, &attributes, argv, environ) == 0 else { return done(false) }
    DispatchQueue.global().async {
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        DispatchQueue.main.async { done(status == 0) }
    }
}

// MARK: - Settings pages shown inside the popups

struct SettingRow: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View { HStack { Text(title); Spacer(); BreezeSwitch(on: on, action: action) }.frame(minHeight: 30) }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    var changed: (() -> Void)?
    private func save(_ k: String, _ v: Any) { store.set(v, forKey: k); changed?() }
    @Published var clock24 = store.bool(forKey: "clock24") { didSet { save("clock24", clock24) } }
    @Published var seconds = store.bool(forKey: "clockSeconds") { didSet { save("clockSeconds", seconds) } }
    @Published var showDate = store.object(forKey: "clockDate") as? Bool ?? true { didSet { save("clockDate", showDate) } }
    @Published var badges = store.object(forKey: "showBadges") as? Bool ?? true { didSet { save("showBadges", badges) } }
    @Published var columns = store.object(forKey: "menuColumns") as? Int ?? 4 { didSet { save("menuColumns", columns) } }
}

struct ClockSettings: View {
    @ObservedObject var p = Prefs.shared
    var body: some View {
        VStack(spacing: 6) {
            SettingRow(title: "24-hour clock", on: p.clock24) { p.clock24.toggle() }
            SettingRow(title: "Show seconds", on: p.seconds) { p.seconds.toggle() }
            SettingRow(title: "Show date", on: p.showDate) { p.showDate.toggle() }
        }.padding(14)
    }
}
struct NotificationSettings: View {
    @ObservedObject var p = Prefs.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingRow(title: "Show unread badges on the panel", on: p.badges) { p.badges.toggle() }
            Text("Per-app notification settings belong to macOS and can't be changed from here.").font(.system(size: 12)).foregroundColor(cDim)
        }.padding(14)
    }
}
struct PowerSettings: View {
    @ObservedObject var sleep = SleepBlock.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingRow(title: "Low Power Mode (asks for your password)", on: ProcessInfo.processInfo.isLowPowerModeEnabled) {
                setLowPower(!ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
            SettingRow(title: "Block sleep and screen locking", on: sleep.on) { sleep.toggle() }
        }.padding(14)
    }
}
struct AudioSettings: View {
    @ObservedObject var m: AudioModel
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Output device").foregroundColor(cDim)
            ForEach(Audio.devices, id: \.0) { d in
                Row(symbol: d.0 == m.output ? "largecircle.fill.circle" : "circle", title: d.1) { m.output = d.0 }
            }
            SettingRow(title: "Mute output", on: m.muted) { m.muted.toggle() }.padding(.top, 8)
        }.padding(12)
    }
}

// MARK: - Saved Wi-Fi networks

final class SavedNetworks: ObservableObject {
    @Published var names: [String] = []
    @Published var status = ""
    let device = CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
    init() {
        runTool("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", device]) { out in
            self.names = out.components(separatedBy: "\n").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
    func join(_ name: String) {
        status = "Connecting to \(name)…"
        runTool("/usr/sbin/networksetup", ["-setairportnetwork", device, name]) { out in
            self.status = out.isEmpty ? "Asked to join \(name)." : out
        }
    }
}

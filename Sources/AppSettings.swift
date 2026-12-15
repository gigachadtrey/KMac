import AppKit
import SwiftUI

/// "KDE Dock Settings": the panel's own options in one window.
struct KDEDockSettingsView: View {
    @ObservedObject var p = Prefs.shared
    @State private var login = isLoginItem(Bundle.main.bundleURL)
    var body: some View {
        Form {
            Section("Taskbar") {
                Toggle("Show unread badges on app icons", isOn: $p.badges)
                Stepper("Start menu columns: \(p.columns)", value: $p.columns, in: 2...6)
                Toggle("Open KDE Dock at login", isOn: Binding(get: { login }, set: { login = $0; setLoginItem(Bundle.main.bundleURL, $0) }))
            }
            Section("Clock") {
                Toggle("24-hour clock", isOn: $p.clock24)
                Toggle("Show seconds", isOn: $p.seconds)
                Toggle("Show date", isOn: $p.showDate)
            }
            Section("Spectacle") {
                Button("Configure Spectacle…") { Spectacle.shared.showSettings() }
            }
            Section("Permissions") {
                Text("Window previews, screenshots, recording, Wi-Fi and Bluetooth each need a macOS permission.").font(.caption).foregroundColor(.secondary)
                Button("Review Permissions…") { runPermissionFlow() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 520)
    }
}

/// Opens the same step-by-step permission walk-through as `kde permissions`, in a Terminal window.
func runPermissionFlow() {
    let app = Bundle.main.bundleURL.path
    let script = "tell application \"Terminal\"\nactivate\ndo script \"open -n '\(app)' --args --permissions; exit\"\nend tell"
    var err: NSDictionary?
    NSAppleScript(source: script)?.executeAndReturnError(&err)
    if err != nil { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!) }
}

final class KDEDockSettings {
    static var window: NSWindow?
    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "KDE Dock Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: KDEDockSettingsView())
            w.center()
            window = w
        }
        Popups.shared.close()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

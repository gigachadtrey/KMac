import AppKit
import AVFoundation
import CoreBluetooth
import CoreLocation
import CoreServices
import ApplicationServices

// `kde permissions`: asks macOS for each permission in turn, as this app. Asking is what puts KDE Dock in the list
// of each Privacy pane, so it only has to be switched on. Each pane is opened, and the next step starts when the
// permission is on, or when Return is pressed in the terminal (which creates the skip file).

final class BluetoothAsker: NSObject, CBCentralManagerDelegate {
    var manager: CBCentralManager?
    func centralManagerDidUpdateState(_ central: CBCentralManager) {}
    func ask() { manager = CBCentralManager(delegate: self, queue: nil) }
}

private func automationAllowed(_ bundleID: String, ask: Bool) -> Bool {
    var address = AEAddressDesc()
    let id = Array(bundleID.utf8)
    guard AECreateDesc(DescType(typeApplicationBundleID), id, id.count, &address) == noErr else { return false }
    defer { AEDisposeDesc(&address) }
    return AEDeterminePermissionToAutomateTarget(&address, typeWildCard, typeWildCard, ask) == noErr
}
private let folders = ["Pictures", "Movies", "Desktop", "Documents", "Downloads"]
private func foldersAllowed() -> Bool {
    let home = FileManager.default.homeDirectoryForCurrentUser
    return folders.allSatisfy { (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent($0).path)) != nil }
}

struct PermissionStep {
    let name: String, pane: String, why: String
    let request: () -> Void
    let granted: () -> Bool
}

func runPermissions() -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let bluetooth = BluetoothAsker()
    let location = CLLocationManager()
    let skip = "/tmp/kde-perm.skip"
    let steps = [
        PermissionStep(name: "Accessibility", pane: "Privacy_Accessibility", why: "window previews, task buttons and window menus",
                       request: { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) },
                       granted: { AXIsProcessTrusted() }),
        PermissionStep(name: "Input Monitoring", pane: "Privacy_ListenEvent", why: "tapping the Command key to open the start menu",
                       request: { _ = CGRequestListenEventAccess() }, granted: { CGPreflightListenEventAccess() }),
        PermissionStep(name: "Screen & System Audio Recording", pane: "Privacy_ScreenCapture", why: "Spectacle and window previews",
                       request: { _ = CGRequestScreenCaptureAccess() }, granted: { CGPreflightScreenCaptureAccess() }),
        PermissionStep(name: "Microphone", pane: "Privacy_Microphone", why: "Spectacle recordings with the microphone",
                       request: { AVCaptureDevice.requestAccess(for: .audio) { _ in } },
                       granted: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }),
        PermissionStep(name: "Automation", pane: "Privacy_Automation", why: "Dock menus, Trash and login items",
                       request: { _ = automationAllowed("com.apple.systemevents", ask: true); _ = automationAllowed("com.apple.finder", ask: true) },
                       granted: { automationAllowed("com.apple.systemevents", ask: false) && automationAllowed("com.apple.finder", ask: false) }),
        PermissionStep(name: "Files & Folders", pane: "Privacy_FilesAndFolders", why: "Spectacle saving to Pictures, Movies and Desktop; the Downloads and Documents folders",
                       request: { _ = foldersAllowed() }, granted: { foldersAllowed() }),
        PermissionStep(name: "Location Services", pane: "Privacy_LocationServices", why: "the Wi-Fi network name and signal strength",
                       request: { location.requestWhenInUseAuthorization() },
                       granted: { let s = location.authorizationStatus; return s == .authorizedAlways }),
        PermissionStep(name: "Bluetooth", pane: "Privacy_Bluetooth", why: "the Bluetooth applet",
                       request: { bluetooth.ask() }, granted: { CBCentralManager.authorization == .allowedAlways }),
    ]
    func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    DispatchQueue.main.async {
        for (i, step) in steps.enumerated() {
            print("\n[\(i + 1)/\(steps.count)] \(step.name): needed for \(step.why).")
            if step.granted() { print("  Already on."); fflush(stdout); continue }
            step.request()
            spin(0.8)
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(step.pane)")!)
            print("  Turn on KDE Dock in the window that opened. It moves on by itself, or press Return here to skip.")
            fflush(stdout)
            let started = Date()
            while !step.granted() && !FileManager.default.fileExists(atPath: skip) && Date().timeIntervalSince(started) < 300 { spin(0.5) }
            if FileManager.default.fileExists(atPath: skip) { try? FileManager.default.removeItem(atPath: skip); print("  Skipped.") }
            else if step.granted() { print("  Turned on.") }
            else { print("  Timed out.") }
            fflush(stdout)
        }
        print("\nDone. Run 'kde restart' so the panel picks up the new permissions.")
        fflush(stdout)
        exit(0)
    }
    app.run()
    exit(0)
}

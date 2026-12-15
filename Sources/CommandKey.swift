import AppKit

/// Detects a tap of ⌘ on its own, like the Meta key on KDE. Shortcuts such as ⌘C or ⌘-click don't count.
struct CommandTap {
    private var downSince: TimeInterval?
    private var spoiled = false

    /// `sinceInput` is how long ago a key, click or scroll last happened. Returns true on a clean tap.
    mutating func update(flags: CGEventFlags, now: TimeInterval, sinceInput: TimeInterval, keyHeld: Bool = false) -> Bool {
        let command = flags.contains(.maskCommand)
        let others = !flags.intersection([.maskShift, .maskControl, .maskAlternate]).isEmpty
        if command {
            if downSince == nil { downSince = now; spoiled = false }
            if others || keyHeld || sinceInput < now - downSince! { spoiled = true }
            return false
        }
        guard let start = downSince else { return false }
        downSince = nil
        return !spoiled && !others && now - start < 0.4 && sinceInput >= now - start
    }
}

/// Watches keyboard and mouse events. macOS only shows other apps' key presses to apps with Input Monitoring
/// permission. Without it ⌘A looks exactly like ⌘ on its own, so the tap stays off until it is granted.
final class CommandWatcher {
    private var tap = CommandTap()
    private var lastInput: TimeInterval = -.infinity
    private var port: CFMachPort?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
        if !start() {
            print("⌘ to open the start menu is off until Input Monitoring is allowed.")
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
                if self?.start() ?? true { timer.invalidate() }
            }
        }
    }

    private func start() -> Bool {
        guard CGPreflightListenEventAccess() else { return false }
        let types: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                 eventsOfInterest: mask, callback: { _, type, event, info in
            Unmanaged<CommandWatcher>.fromOpaque(info!).takeUnretainedValue().handle(type, event.flags)
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port = port else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        return true
    }

    func handle(_ type: CGEventType, _ flags: CGEventFlags) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tap = CommandTap()      // events were missed, so forget any half-finished tap
            if let port = port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if type != .flagsChanged { lastInput = now; return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if tap.update(flags: flags, now: now, sinceInput: now - lastInput) {
            // The app switcher changes the front app just after ⌘ is released; a real tap never does.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == front { self.action() }
            }
        }
    }
}

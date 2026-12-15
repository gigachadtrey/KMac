import AppKit

// /Applications/Lock.app is a small launcher that runs its lock screen as a Python script.
// While that script is running, the panel gets out of the way and its shortcuts stay quiet.

private func arguments(of pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
    // Layout: argc, the executable path, padding, then the arguments, all NUL separated.
    let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
    let parts = buffer[4..<size].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    return Array(parts.dropFirst().prefix(argc))
}

func isLockRunning() -> Bool {
    var pids = [pid_t](repeating: 0, count: 8192)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    return pids.prefix(max(0, count)).contains { pid in
        // Only the interpreter's script argument counts, not a command that merely mentions the file.
        arguments(of: pid).prefix(2).dropFirst().contains {
            URL(fileURLWithPath: $0).standardized.path.hasSuffix("/Lock.app/Contents/Resources/test2.py")
        }
    }
}

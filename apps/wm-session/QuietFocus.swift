import ApplicationServices
import Darwin

/// Private and optional. Moves the keyboard without changing the window order, which no public call
/// can do. Only for a workspace with a float. A missing symbol means the ordinary raise and activate.
/// A reply is not proof. The caller reads the focus and the order back.
enum QuietFocus {
    private typealias Find = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias Front = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
    private typealias Post = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafePointer<UInt8>) -> Int32
    private static let calls: (find: Find, front: Front, post: Post)? = {
        guard let process = dlopen(nil, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        defer { dlclose(process) }
        guard let find = dlsym(process, "GetProcessForPID"),
              let front = dlsym(process, "_SLPSSetFrontProcessWithOptions"),
              let post = dlsym(process, "SLPSPostEventRecordTo") else { return nil }
        return (unsafeBitCast(find, to: Find.self), unsafeBitCast(front, to: Front.self),
                unsafeBitCast(post, to: Post.self))
    }()
    static var available: Bool { calls != nil }

    /// Makes the app active without moving any window.
    static func activate(_ pid: pid_t, window: UInt32) -> Bool {
        guard let calls else { return false }
        var app = ProcessSerialNumber()
        let userGenerated: UInt32 = 0x200
        return calls.find(pid, &app) == noErr && calls.front(&app, window, userGenerated) == 0
    }

    /// Gives this window the keyboard and leaves it where it is in the stack.
    /// `sibling` is the focused window when it belongs to the same app.
    static func take(_ pid: pid_t, window: UInt32, from sibling: UInt32? = nil) -> Bool {
        guard let calls else { return false }
        var app = ProcessSerialNumber()
        guard calls.find(pid, &app) == noErr else { return false }
        func post(_ window: UInt32, _ kind: UInt8, _ fields: [Int: UInt8]) -> Bool {
            var record = [UInt8](repeating: 0, count: 0xf8)
            record[0x04] = 0xf8
            record[0x08] = kind
            withUnsafeBytes(of: window.littleEndian) { record.replaceSubrange(0x3c..<0x40, with: $0) }
            for (at, value) in fields { record[at] = value }
            return calls.post(&app, record) == 0
        }
        if let sibling, sibling != window {
            guard post(sibling, 0x0d, [0x8a: 2]) else { return false }
            // Some apps drop the second notice when both arrive together.
            usleep(40_000)
            guard post(window, 0x0d, [0x8a: 1]) else { return false }
        }
        guard activate(pid, window: window) else { return false }
        // A press and release outside the window. AppKit makes it key without a click.
        var outside: [Int: UInt8] = [0x3a: 0x10]
        for at in stride(from: 0x14, through: 0x2c, by: 8) {
            for (offset, byte) in [0x80, 0x84, 0x2e, 0xc1].enumerated() { outside[at + offset] = UInt8(byte) }
        }
        return post(window, 1, outside) && post(window, 2, outside)
    }
}

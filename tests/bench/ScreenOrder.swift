// Opt-in parity oracle. Screen order plus optional numeric ID/owner
// matches over a private pipe to the local test driver. Never log rows.
// No NSScreen access when type-checking or when invoked without the live gate.
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
guard (args == ["--live"] || args == ["--live", "--owners"]), isatty(STDOUT_FILENO) == 0 else {
    exit(64)
}
let screens = NSScreen.screens
guard (1..<64).contains(screens.count) else { exit(1) }
for screen in screens {
    guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else {
        exit(1)
    }
    print(number.uint32Value)
}
if args.count == 2 {
    var info = stat()
    guard fstat(STDOUT_FILENO, &info) == 0, info.st_mode & S_IFMT == S_IFIFO,
          let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
          (1...65_536).contains(rows.count) else { exit(1) }
    for row in rows {
        guard let window = row[kCGWindowNumber as String] as? UInt32,
              let pid = row[kCGWindowOwnerPID as String] as? Int32 else { continue }
        print(window, pid)
    }
}

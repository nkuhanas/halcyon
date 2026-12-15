// Opt-in parity oracle. Return only the current AppKit order to the test driver.
// No NSScreen access when type-checking or when invoked without the live gate.
import AppKit

guard Array(CommandLine.arguments.dropFirst()) == ["--live"], isatty(STDOUT_FILENO) == 0 else {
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

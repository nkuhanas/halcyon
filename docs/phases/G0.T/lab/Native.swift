// No CG images or desktop inventory leave the process. Read bounds only, with no target argument.
import AppKit
import ApplicationServices

private func displayChanged(_: CGDirectDisplayID, _: CGDisplayChangeSummaryFlags, _: UnsafeMutableRawPointer?)
{}

func measure(_ name: String, _ n: Int, _ warm: Int = 5, _ body: (Int) -> Bool) {
    var failed: Int32 = 0
    for i in 0..<(warm + n) {
        if i == warm { bench_begin(name, n) }
        let t = now_ns()
        let ok = autoreleasepool { body(i) }
        if i >= warm {
            bench_sample(now_ns() - t)
            if !ok { failed += 1 }
        }
    }
    bench_end(0, UInt64(n), 0, 0, failed)
}
private func telemetry() -> Bool {
    var stats = vm_statistics64_data_t()
    let count = MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride
    var size = mach_msg_type_number_t(count)
    let r = withUnsafeMutablePointer(to: &stats) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: count) { values in
            host_statistics64(mach_host_self(), HOST_VM_INFO64, values, &size)
        }
    }
    return r == KERN_SUCCESS && stats.active_count > 0 && ProcessInfo.processInfo.thermalState.rawValue >= 0
}

private func platform() {
    measure("displayList", 300) { _ in
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(32, &ids, &n) == .success, n > 0 else { return false }
        return ids.prefix(Int(n)).allSatisfy { !CGDisplayBounds($0).isEmpty }
    }
    measure("displayObserve", 100) { _ in
        guard CGDisplayRegisterReconfigurationCallback(displayChanged, nil) == .success else { return false }
        return CGDisplayRemoveReconfigurationCallback(displayChanged, nil) == .success
    }
    measure("telemetry", 800) { _ in telemetry() }
    measure("windowList", 12, 1) { _ in
        guard
            let rows = CGWindowListCopyWindowInfo(
                [.optionAll, .excludeDesktopElements],
                kCGNullWindowID) as? [[String: Any]]
        else { return false }
        var valid = 0
        for row in rows {
            if let b = row[kCGWindowBounds as String] as? [String: Any],
                let f = CGRect(dictionaryRepresentation: b as CFDictionary), !f.isEmpty
            {
                valid += 1
            }
        }
        return valid > 0
    }
    let symbols = [
        "CGVirtualDisplay", "CGVirtualDisplayDescriptor", "CGVirtualDisplayMode", "CGVirtualDisplaySettings",
    ]
    let present = symbols.reduce(0) { $0 + (NSClassFromString($1) == nil ? 0 : 1) }
    let capture = CGPreflightScreenCaptureAccess()
    print("{\"classes\":\(present),\"capturePreflight\":\(capture)}")
}

#if !GRAPHICAL && !CAPTURE
    @main struct Platform {
        static func main() { platform() }
    }
#endif

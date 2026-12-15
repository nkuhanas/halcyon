// Process-local Core Foundation delivery only. No system event or input source.
import Foundation

private struct Receiver {
    let info = ProcessInfo.processInfo
    var deliveries = 0
}

private nonisolated func delivered(
    _: CFNotificationCenter?, _ observer: UnsafeMutableRawPointer?, _: CFNotificationName?,
    _: UnsafeRawPointer?, _: CFDictionary?
) {
    let p = observer!.assumingMemoryBound(to: Receiver.self)
    guard pthread_main_np() == 0, p.pointee.info.thermalState.rawValue >= 0 else { exit(72) }
    p.pointee.deliveries += 1
}

private nonisolated func trial(_ name: String, _ body: () -> Void) {
    for i in 0..<4064 {
        if i == 64 { bench_begin(name, 4000) }
        let t = now_ns()
        body()
        if i >= 64 { bench_sample(now_ns() - t) }
    }
    bench_end(4064, 4000, 0, 0, 0)
}

private nonisolated func runLocal() {
    guard pthread_main_np() == 0 else { exit(73) }
    let center = CFNotificationCenterGetLocalCenter()!
    let name = CFStringCreateWithCString(nil, "local.qualification.event", 0x0800_0100)!
    let key = CFNotificationName(rawValue: name)
    let slot = UnsafeMutablePointer<Receiver>.allocate(capacity: 1)
    slot.initialize(to: Receiver())
    defer {
        slot.deinitialize(count: 1)
        slot.deallocate()
    }
    func register() {
        CFNotificationCenterAddObserver(center, slot, delivered, name, nil, .deliverImmediately)
    }
    func clear() { CFNotificationCenterRemoveObserver(center, slot, key, nil) }
    func post() { CFNotificationCenterPostNotification(center, key, nil, nil, true) }

    trial("objc") {
        guard slot.pointee.info.thermalState.rawValue >= 0 else { exit(74) }
    }
    trial("observe") {
        register()
        clear()
    }
    post()
    precondition(slot.pointee.deliveries == 0)
    register()
    trial("notify") { post() }
    precondition(slot.pointee.deliveries == 4064)
    clear()
    post()
    precondition(slot.pointee.deliveries == 4064)
}

@main struct Interop {
    static func main() {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { @Sendable in
            autoreleasepool { runLocal() }
            done.signal()
        }
        guard done.wait(timeout: .now() + 5) == .success else { exit(75) }
    }
}

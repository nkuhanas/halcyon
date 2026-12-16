import ApplicationServices
import CoreFoundation
import Synchronization

// Invalidation only. No AX object, key, name or window number is sent to
// the main actor. Removing the callback before teardown makes a late
// notification harmless, including when the OS recycles a process ID.
final class WindowSignals {
    private static let routes = Mutex<[ObjectIdentifier: AsyncStream<Void>.Continuation]>([:])
    private let observer: AXObserver

    init?(_ life: Lifetime, sink: AsyncStream<Void>.Continuation) {
        var source: AXObserver?
        guard life.current, AXObserverCreate(life.pid, { observer, _, _, _ in
            let destination = WindowSignals.routes.withLock { $0[ObjectIdentifier(observer)] }
            destination?.yield(())
        }, &source) == .success, let source else { return nil }
        observer = source
        Self.routes.withLock { $0[ObjectIdentifier(source)] = sink }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(source), .commonModes)
        let app = AXUIElementCreateApplication(life.pid)
        guard AXUIElementSetMessagingTimeout(app, 0.025) == .success, life.current else { return }
        // Some applications omit these notifications. The bounded
        // census is independent and remains authoritative in either case.
        _ = AXObserverAddNotification(source, app, kAXWindowCreatedNotification as CFString, nil)
        _ = AXObserverAddNotification(source, app, kAXFocusedWindowChangedNotification as CFString, nil)
        _ = AXObserverAddNotification(source, app, kAXWindowMovedNotification as CFString, nil)
        _ = AXObserverAddNotification(source, app, kAXWindowResizedNotification as CFString, nil)
    }

    func watch(_ item: NativeWindow) {
        // Scope destruction to the actual window, never every widget.
        guard item.life.current else { return }
        _ = AXObserverAddNotification(observer, item.element, kAXUIElementDestroyedNotification as CFString, nil)
    }

    deinit {
        Self.routes.withLock { $0[ObjectIdentifier(observer)] = nil }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

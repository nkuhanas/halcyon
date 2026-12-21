import ApplicationServices
import CoreFoundation
import Synchronization

// Invalidation only. No AX object, key, name or window number is sent to
// the main actor. Removing the callback before teardown makes a late
// notification harmless, including when the OS recycles a process ID.
final class WindowSignals {
    private struct Route {
        let sink: AsyncStream<Void>.Continuation
        var changed: UInt64 = 0
    }
    private static let routes = Mutex<[ObjectIdentifier: Route]>([:])
    private let observer: AXObserver

    // Revisit a deferred window if its own app changes AX focus without
    // changing the foreground process. Moves and resizes never rearm it.
    var activation: UInt64 {
        Self.routes.withLock { $0[ObjectIdentifier(observer)]?.changed ?? 0 }
    }

    init?(_ life: Lifetime, sink: AsyncStream<Void>.Continuation) {
        var source: AXObserver?
        guard life.current, AXObserverCreate(life.pid, { observer, _, name, _ in
            let changed = CFEqual(name, kAXFocusedWindowChangedNotification as CFString)
                || CFEqual(name, kAXWindowCreatedNotification as CFString)
            let key = ObjectIdentifier(observer)
            let destination = WindowSignals.routes.withLock { routes in
                if changed { routes[key]?.changed &+= 1 }
                return routes[key]?.sink
            }
            destination?.yield(())
        }, &source) == .success, let source else { return nil }
        observer = source
        Self.routes.withLock { $0[ObjectIdentifier(source)] = Route(sink: sink) }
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

    // The placement lane releases this, but the main run loop delivers the
    // notifications. Removed from here, an observer could be freed between
    // the main thread taking a message and calling back. Remove and release
    // it on the main thread instead.
    deinit {
        Self.routes.withLock { $0[ObjectIdentifier(observer)] = nil }
        Self.release(observer)
    }

    private static func release(_ observer: AXObserver) {
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopRemoveSource(main, AXObserverGetRunLoopSource(observer), .commonModes)
        }
        CFRunLoopWakeUp(main)
    }
}

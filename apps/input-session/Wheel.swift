import ApplicationServices
import Darwin
import PointerPolicy

/// Private, read-only identity adapter. Never guess from the last device,
/// the mouse position, scroll precision, acceleration or timing.
private struct Sender {
    typealias Copy = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    typealias Identify = @convention(c) (CFTypeRef) -> UInt64
    let copyEvent: Copy
    let identify: Identify

    init?() {
        let process = UnsafeMutableRawPointer(bitPattern: -2)
        guard let copy = dlsym(process, "CGEventCopyIOHIDEvent"),
              let read = dlsym(process, "IOHIDEventGetSenderID") else { return nil }
        copyEvent = unsafeBitCast(copy, to: Copy.self)
        identify = unsafeBitCast(read, to: Identify.self)
    }

    func service(_ event: CGEvent) -> UInt64? {
        guard let underlying = copyEvent(event)?.takeRetainedValue() else { return nil }
        let number = identify(underlying)
        return number == 0 ? nil : number
    }
}

package enum Wheel {
    // Read before modifying. The fields may be derived from each other.
    // Preserve horizontal movement, modifiers, phases and timing.
    @discardableResult
    package static func transform(_ event: CGEvent, sender: UInt64?, matching ids: Set<UInt64>) -> Bool {
        guard event.type == .scrollWheel, let sender, sender != 0, ids.contains(sender),
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 else { return false }
        let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let points = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        guard lines > Int64(Int32.min), lines <= Int64(Int32.max), fixed.isFinite, points.isFinite,
              lines != 0 || fixed != 0 || points != 0 else { return false }
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lines)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixed)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: -points)
        return true
    }
}

/// This callback runs on the main run loop of the headless input process.
/// No disk, actor hops, journal work, device scans, event creation or repost.
@MainActor
final class ScrollFilter {
    private let sender = Sender()
    private var ids = Set<UInt64>()
    private var source: CFRunLoopSource?
    private var tap: CFMachPort?
    private(set) var reversed: UInt64 = 0
    private(set) var passed: UInt64 = 0
    private(set) var interruptions: UInt64 = 0
    var interrupted: (() -> Void)?

    var supported: Bool { sender != nil }

    // Same location, mask and mode as the writer. This probe never
    // installs a run loop source and cannot transform or post events.
    static func preflight() -> Bool {
        guard AXIsProcessTrusted(), let port = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil)
        else { return false }
        CFMachPortInvalidate(port)
        return true
    }

    func configure(_ matches: Set<UInt64>) -> PointerStatus.Wheel {
        guard !matches.isEmpty else { stop(); return .inactive }
        guard supported else { stop(); return .unsupported }
        guard AXIsProcessTrusted() else { stop(); return .needsAccess }
        if let tap, CGEvent.tapIsEnabled(tap: tap) {
            ids = matches
            return .ready
        }
        stop()
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                  options: .defaultTap, eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
                  callback: { _, type, event, opaque in
                      if let opaque {
                          MainActor.assumeIsolated {
                              let filter = Unmanaged<ScrollFilter>.fromOpaque(opaque).takeUnretainedValue()
                              filter.process(type, event)
                          }
                      }
                      return Unmanaged.passUnretained(event)
                  }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return .unavailable }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { stop(); return .unavailable }
        ids = matches
        return .ready
    }

    private func process(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            ids.removeAll()
            interruptions &+= 1
            DispatchQueue.main.async { [weak self] in self?.interrupted?() }
            return
        }
        guard type == .scrollWheel, !ids.isEmpty else { return }
        if Wheel.transform(event, sender: sender?.service(event), matching: ids) { reversed &+= 1 }
        else { passed &+= 1 }
    }

    func stop() {
        ids.removeAll()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }
}

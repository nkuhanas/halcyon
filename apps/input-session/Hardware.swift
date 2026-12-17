import Darwin
import DesktopProfile
import Foundation
import IOKit
import IOKit.hidsystem
import PointerPolicy

extension PointerAttachment {
    package static func kind(builtIn: Bool, pad: Bool, transport: String?, type: String) -> PointerDevice.Kind? {
        if builtIn { return pad && type == "HIDTrackpadAcceleration" ? .builtInTrackpad : nil }
        guard !pad, type == "HIDMouseAcceleration" else { return nil }
        switch transport {
        case "USB": return .usbMouse
        case "Bluetooth", "Bluetooth Low Energy": return .bluetoothMouse
        default: return nil
        }
    }
}

/// Enumerate services, never raw HID reports. macOS 26's simple client
/// can hide resolution and acceleration properties. Use an unscheduled
/// full client when available. No HID system-wide setter is supported.
struct Hardware: PointerPort {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?
    private let client: IOHIDEventSystemClient
    let inventory: [PointerAttachment]
    private var handles: [PointerAttachment: IOHIDServiceClient] = [:]

    init() throws {
        if let entry = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOHIDEventSystemClientCreate"),
           let instance = unsafeBitCast(entry, to: Create.self)(nil) {
            client = instance.takeRetainedValue()
        } else {
            client = IOHIDEventSystemClientCreateSimpleClient(nil)
        }
        guard let all = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient], all.count <= 2048
        else { throw PointerFailure.storage }
        var list = [PointerAttachment]()
        for service in all {
            guard let attachment = Self.identify(service) else { continue }
            list.append(attachment)
            handles[attachment] = service
        }
        inventory = list
    }

    private static func identify(_ service: IOHIDServiceClient) -> PointerAttachment? {
        func read(_ key: String) -> CFTypeRef? {
            IOHIDServiceClientCopyProperty(service, key as CFString)
        }
        guard IOHIDServiceClientConformsTo(service, 1, 2) != 0,
              let id = IOHIDServiceClientGetRegistryID(service) as? NSNumber, id.uint64Value > 0,
              let vendor = read("VendorID") as? UInt16, let product = read("ProductID") as? UInt16,
              let type = read("HIDPointerAccelerationType") as? String else { return nil }
        let builtIn = (read("Built-In") as? NSNumber)?.boolValue == true
        let pad = IOHIDServiceClientConformsTo(service, 13, 5) != 0
        let transport = read("Transport") as? String
        guard let kind = PointerAttachment.kind(builtIn: builtIn, pad: pad, transport: transport, type: type)
        else { return nil }
        let device = PointerDevice(kind, vendor, product)
        return device.valid ? PointerAttachment(device, service: id.uint64Value) : nil
    }

    private func key(_ property: PointerProperty) -> CFString {
        switch property {
        case .linear: "HIDUseLinearScalingMouseAcceleration" as CFString
        case .resolution: "HIDPointerResolution" as CFString
        case .mouseAcceleration: "HIDMouseAcceleration" as CFString
        case .trackpadAcceleration: "HIDTrackpadAcceleration" as CFString
        }
    }

    func filterRecords() -> [NSDictionary] {
        IOHIDEventSystemClientCopyProperty(client, "ServiceRecords" as CFString) as? [NSDictionary] ?? []
    }

    func stillConnected(_ target: PointerAttachment) -> Bool {
        guard let handle = handles[target], Self.identify(handle) == target,
              let current = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient],
              current.count <= 2048 else { return false }
        return current.compactMap(Self.identify).filter { $0.device == target.device } == [target]
    }

    func read(_ property: PointerProperty, on target: PointerAttachment) -> Int32? {
        guard let handle = handles[target] else { return nil }
        if let value = IOHIDServiceClientCopyProperty(handle, key(property)) as? NSNumber {
            return Int32(exactly: value.doubleValue)
        }
        guard property == .trackpadAcceleration, target.device.kind == .builtInTrackpad,
              Self.identify(handle) == target else { return nil }
        let info = IOHIDServiceClientCopyProperty(handle, "ServicePluginDebug" as CFString)
        return ServiceReadback.configuredTrackpad(info as? NSDictionary)
    }

    func write(_ property: PointerProperty, _ value: Int32, on target: PointerAttachment) -> Bool {
        guard (property == .trackpadAcceleration) == (target.device.kind == .builtInTrackpad),
              let handle = handles[target], Self.identify(handle) == target else { return false }
        return IOHIDServiceClientSetProperty(handle, key(property), NSNumber(value: value))
    }
}

/// IOKit registration sends an initial iterator which must be drained to arm
/// notifications. Device matching only, no IOHIDManagerOpen and no polling.
@MainActor
final class Attachments {
    private var port: IONotificationPortRef?
    private var iterators = [io_iterator_t]()
    var changed: (() -> Void)?

    private static func drain(_ iterator: io_iterator_t) {
        while true {
            let object = IOIteratorNext(iterator)
            if object == IO_OBJECT_NULL { return }
            IOObjectRelease(object)
        }
    }

    func start() -> Bool {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in ["IOHIDEventService", "IOHIDDevice"] {
            for message in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                let rc = IOServiceAddMatchingNotification(port, message, IOServiceMatching(name),
                    { opaque, events in
                        MainActor.assumeIsolated {
                            Attachments.drain(events)
                            guard let opaque else { return }
                            let owner = Unmanaged<Attachments>.fromOpaque(opaque).takeUnretainedValue()
                            owner.changed?()
                        }
                    }, context, &iterator)
                guard rc == KERN_SUCCESS else { stop(); return false }
                Self.drain(iterator)
                iterators.append(iterator)
            }
        }
        return true
    }

    func stop() {
        changed = nil
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }
}

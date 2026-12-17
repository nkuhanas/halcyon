import Darwin
import DesktopProfile
import Foundation
import IOKit.hidsystem
import KeyboardPolicy
import PointerPolicy

/// The transport changes only keys that would otherwise be converted into
/// a latching lock or a system gesture before an app sees a down/up pair.
/// No letter, number, shortcut, app condition or action runs at this level.
package struct KeyService: Codable, Equatable, Sendable {
    package let sender: UInt64
    package let device: KeyDevice
    package let integrated: Bool

    package init(sender: UInt64, device: KeyDevice, integrated: Bool) {
        self.sender = sender
        self.device = device
        self.integrated = integrated
    }

    package var mapping: [[String: UInt64]] {
        func pair(_ source: UInt64, _ destination: UInt64) -> [String: UInt64] {
            ["HIDKeyboardModifierMappingSrc":source, "HIDKeyboardModifierMappingDst":destination]
        }
        var pairs = [pair(0x700000039, 0x70000006e)] // Caps → F19
        if integrated { pairs.append(pair(0xff00000003, 0x70000006d)) } // Globe → F18
        else { pairs.append(pair(0x700000046, 0x70000006b)) } // Print → F16
        return pairs
    }

    package func key(code: UInt16) -> PhysicalKey {
        switch code {
        case PhysicalKey.f19.code: .caps
        case 106 where !integrated: .printScreen
        default: PhysicalKey(code: code)
        }
    }
}

/// Refuse a competing remapper even if the console agent has no visible app.
/// Root driver services alone are not the user-session rule evaluator.
enum Incumbent {
    static func active() -> Bool {
        var pids = [Int32](repeating: 0, count: 8192)
        let capacity = Int32(pids.count * MemoryLayout<Int32>.size)
        let length = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, capacity)
        guard length > 0, length < capacity else { return true }
        var path = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        for pid in pids.prefix(Int(length) / MemoryLayout<Int32>.size) where pid > 1 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let image = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if image.hasSuffix("/Karabiner-Core-Service") || image.hasSuffix("/Karabiner-Console-User-Server") {
                return true
            }
        }
        return false
    }
}

typealias ServiceMapping = [[String: UInt64]]

/// No shared or persistent preference setter. The owning helper only
/// touches empty, physically identified services and restores conditionally.
struct HIDKeyboards {
    private let client: IOHIDEventSystemClient
    private var handles: [UInt64: IOHIDServiceClient] = [:]
    private(set) var list: [KeyService] = []

    init(allowed: Set<KeyDevice>) throws {
        client = IOHIDEventSystemClientCreateSimpleClient(nil)
        guard let all = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient], all.count <= 2048
        else { throw KeyIssue.device }
        for service in all {
            guard let info = Self.describe(service), info.integrated || allowed.contains(info.device) else { continue }
            guard handles[info.sender] == nil, list.count < 16 else { throw KeyIssue.device }
            list.append(info)
            handles[info.sender] = service
        }
        list.sort { $0.sender < $1.sender }
    }

    static func describe(_ handle: IOHIDServiceClient) -> KeyService? {
        func read(_ key: String) -> CFTypeRef? { IOHIDServiceClientCopyProperty(handle, key as CFString) }
        guard IOHIDServiceClientConformsTo(handle, 1, 6) != 0,
              let id = IOHIDServiceClientGetRegistryID(handle) as? NSNumber, id.uint64Value != 0,
              let vendor = read("VendorID") as? UInt16, let product = read("ProductID") as? UInt16 else { return nil }
        let builtIn = (read("Built-In") as? NSNumber)?.boolValue == true
        let physical = read("Transport") as? String ?? ""
        guard builtIn || ["USB", "Bluetooth", "Bluetooth Low Energy"].contains(physical) else { return nil }
        return KeyService(sender: id.uint64Value, device: KeyDevice(vendor: vendor, product: product), integrated: builtIn)
    }

    func mapping(_ info: KeyService) throws -> ServiceMapping {
        guard let handle = handles[info.sender], Self.describe(handle) == info else { throw KeyIssue.device }
        guard let actual = IOHIDServiceClientCopyProperty(handle, "UserKeyMapping" as CFString) else { return [] }
        guard let pairs = actual as? ServiceMapping else { throw KeyIssue.device }
        return pairs
    }

    func change(_ info: KeyService, from previous: ServiceMapping, to next: ServiceMapping) throws {
        guard let handle = handles[info.sender], try mapping(info) == previous,
              IOHIDServiceClientSetProperty(handle, "UserKeyMapping" as CFString, next as CFArray),
              try mapping(info) == next else { throw KeyIssue.device }
    }

    static func toggleLock() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &port) == KERN_SUCCESS else {
            return false
        }
        defer { IOServiceClose(port) }
        var before = false
        var after = false
        return IOHIDGetModifierLockState(port, Int32(kIOHIDCapsLockState), &before) == KERN_SUCCESS
            && IOHIDSetModifierLockState(port, Int32(kIOHIDCapsLockState), !before) == KERN_SUCCESS
            && IOHIDGetModifierLockState(port, Int32(kIOHIDCapsLockState), &after) == KERN_SUCCESS && before != after
    }
}

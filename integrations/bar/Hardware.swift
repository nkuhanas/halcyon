import Darwin
import Foundation
import IOKit
import NativeBar
import SystemConfiguration

package enum Hardware {
    // These registry properties are optional driver data. In particular,
    // device presence alone says nothing about GPU utilization.
    private static func property(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    package static func gpu() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        for _ in 0..<16 {
            let object = IOIteratorNext(iterator)
            guard object != 0 else { break }
            defer { IOObjectRelease(object) }
            if let values = property(object, "PerformanceStatistics") as? [String: Any],
               let percent = values["Device Utilization %"] as? Int, (0...100).contains(percent) {
                return percent
            }
        }
        return nil
    }

    // Read the policy itself. Do not touch power assertions or run the
    // predecessor's synchronizing callback from a read path.
    package static func sleepDisabled() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return property(service, "SleepDisabled") as? Bool
    }

    package static func classify(primary: String?, order: [String], active: Set<String>,
                                 wireless: Set<String>) -> Carrier {
        // A tunnel may be the primary route. Retain service order across
        // simultaneous physical links instead of identifying utun as Wi-Fi.
        for name in [primary].compactMap({ $0 }) + order + active.sorted() where active.contains(name) {
            guard name.hasPrefix("en"), name.count > 2, name.dropFirst(2).allSatisfy({ $0.isNumber }) else { continue }
            return wireless.contains(name) ? .wifi : .ethernet
        }
        return .offline
    }

    package static func carrier() -> Carrier? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        var active = Set<String>()
        var link = head
        let required = UInt32(IFF_UP | IFF_RUNNING)
        for _ in 0..<4096 {
            guard let node = link else { break }
            link = node.pointee.ifa_next
            guard node.pointee.ifa_flags & required == required,
                  node.pointee.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: node.pointee.ifa_name)
            if name.hasPrefix("en") { active.insert(name) }
        }
        guard link == nil else { return nil }
        if active.isEmpty { return .offline }
        guard let store = SCDynamicStoreCreate(nil, "Halcyon bar" as CFString, nil, nil),
              let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        var wifi = Set<String>()
        var known = Set<String>()
        for item in all {
            guard let interface = SCNetworkInterfaceGetBSDName(item) as String? else { continue }
            known.insert(interface)
            if SCNetworkInterfaceGetInterfaceType(item) as String? == kSCNetworkInterfaceTypeIEEE80211 as String {
                wifi.insert(interface)
            }
        }
        func dictionary(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        }
        for interface in active {
            if dictionary("State:/Network/Interface/\(interface)/Link")?["Active"] as? Bool == false {
                active.remove(interface)
            }
        }
        guard active.isSubset(of: known) else { return nil }
        let primary = dictionary("State:/Network/Global/IPv4")?["PrimaryInterface"] as? String
        let services = dictionary("Setup:/Network/Global/IPv4")?["ServiceOrder"] as? [String] ?? []
        let order = services.prefix(128).compactMap {
            dictionary("Setup:/Network/Service/\($0)/Interface")?["DeviceName"] as? String
        }
        return classify(primary: primary, order: order, active: active, wireless: wifi)
    }
}

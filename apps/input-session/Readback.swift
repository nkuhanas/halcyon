import DesktopProfile
import Foundation
import PointerPolicy

/// Match service-scoped replies only. Never substitute the system pointer
/// setting, which can differ from every individual device's acceleration.
package enum ServiceReadback {
    private static func fixed(_ value: Any?) -> Int32? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let exact = Int32(exactly: number.doubleValue) else { return nil }
        return exact
    }

    /// The built-in trackpad on macOS 26 can expose its configured value
    /// only through this service's own plugin. No gesture history is read.
    package static func configuredTrackpad(_ info: NSDictionary?) -> Int32? {
        let values = info?["CachedProperties"] as? NSDictionary
        return fixed(values?["HIDTrackpadAcceleration"])
    }

    /// Slow, independent diagnostic requested by an owner. A plugin cache
    /// hit is insufficient here. Confirm the actual pointer filter value
    /// for the exact service, or report a missing or conflicting observation.
    package static func applied(_ id: UInt64, type: String, records: [NSDictionary]) -> Int32? {
        guard id > 0, records.count <= 2048 else { return nil }
        let matches = records.filter { $0["IORegistryEntryID"] as? UInt64 == id }
        guard matches.count == 1, let filters = matches[0]["ServiceFilterDebug"] as? [NSDictionary],
              filters.count <= 128 else { return nil }
        let pointers = filters.compactMap { $0["plugin"] as? NSDictionary }
            .filter { $0["Class"] as? String == "IOHIDPointerScrollFilter" }
        guard pointers.count == 1, pointers[0]["HIDPointerAccelerationType"] as? String == type else { return nil }
        return fixed(pointers[0]["PointerAccelerationValue"])
    }
}

extension Hardware {
    struct Reading: Encodable {
        enum Result: String, Encodable { case offline, ambiguous, unavailable, different, confirmed }
        let device: PointerDevice.Kind
        let tuning: Result
    }

    func inspect(_ preferences: PointerPreferences) -> [Reading] {
        let records = filterRecords()
        return zip(preferences.defaults, preferences.values).map { rule, tuning in
            let kind = rule.device.kind
            let candidates = inventory.filter { $0.device == rule.device }
            guard let target = candidates.first else { return Reading(device: kind, tuning: .offline) }
            guard candidates.count == 1, inventory.filter({ $0.service == target.service }).count == 1
            else { return Reading(device: kind, tuning: .ambiguous) }
            let type = kind == .builtInTrackpad ? "HIDTrackpadAcceleration" : "HIDMouseAcceleration"
            guard let acceleration = ServiceReadback.applied(target.service, type: type, records: records),
                  stillConnected(target) else { return Reading(device: kind, tuning: .unavailable) }
            var fits = acceleration == tuning.accelerationFixed
            if let goal = tuning.resolutionFixed {
                guard let resolution = read(.resolution, on: target) else {
                    return Reading(device: kind, tuning: .unavailable)
                }
                fits = fits && goal == resolution && (read(.linear, on: target) ?? 0) == 0
            }
            return Reading(device: kind, tuning: fits ? .confirmed : .different)
        }
    }
}

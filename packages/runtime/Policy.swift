import DesktopCore
import Foundation
import LocalSystem

package enum Profile {
    // Versioned built-in policy only in R1. No user-writable file or environment override.
    private static let json = """
        {"version":1,"banks":[["laptop",10],["external",10]],
         "maxAgeMs":{"backend":60000,"topology":15000,"placement":5000,"focus":2000,"membership":5000}}
        """
    package static func load() throws -> DesktopPolicy { try parse(Data(json.utf8)) }
    package static func parse(_ data: Data) throws -> DesktopPolicy {
        guard data.count < 4096,
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            Set(object.keys) == ["version", "banks", "maxAgeMs"],
            object["version"] as? Int == 1,
            let fields = object["maxAgeMs"] as? [String: Int],
            let groups = object["banks"] as? [[Any]],
            fields.count == Facet.allCases.count, groups.count == 2
        else { throw Reason.invalidPolicy }
        var ttl: [Facet: UInt64] = [:]
        for field in Facet.allCases {
            guard let limit = fields[field.rawValue], (100...3_600_000).contains(limit) else {
                throw Reason.invalidPolicy
            }
            ttl[field] = UInt64(limit) * ms
        }
        var banks: [Bank] = []
        var start = 1
        for (group, role) in zip(groups, [Bank.Role.laptop, .external]) {
            guard group.count == 2, group.first as? String == role.rawValue,
                let size = group.last as? Int, size == 10
            else { throw Reason.invalidPolicy }
            banks.append(Bank(role, slots: (start..<(start + size)).map { SpaceID("owner.\($0)") }))
            start += size
        }
        return try DesktopPolicy(banks: banks, lifetimes: ttl)
    }
}

import DesktopCore
import Foundation
import LocalSystem

package enum Action: String, CaseIterable, Codable, Sendable {
    case capabilities, status, snapshot, health, explain, watch
    package var descriptor: Descriptor {
        let detail: String
        switch self {
        case .capabilities: detail = "Discover the available reads and limits"
        case .status: detail = "Inspect workspace focus, coverage and occupancy"
        case .snapshot: detail = "Read the scoped workspace, display and window projection"
        case .health: detail = "Check the source, freshness, limits and local operation totals"
        case .explain: detail = "Explain recent revisions with their attribution limits"
        case .watch: detail = "Subscribe to change notices for a bounded interval"
        }
        let fresh = Parameter(name: "fresh", type: .boolean, defaultFlag: false)
        let arguments: [Parameter]
        switch self {
        case .capabilities: arguments = []
        case .watch:
            arguments = [
                Parameter(name: "limit", type: .integer, minimum: 1, maximum: 1000, defaultNumber: 20),
                Parameter(name: "seconds", type: .integer, minimum: 1, maximum: 3600, defaultNumber: 30),
                Parameter(name: "after", type: .cursor),
            ]
        case .status, .snapshot:
            arguments = [fresh, Parameter(name: "bank", type: .integer, minimum: 1, maximum: 2)]
        case .health, .explain: arguments = [fresh]
        }
        return Descriptor(
            id: rawValue, summary: detail, requiresSession: self == .watch, arguments: arguments,
            result: self == .watch ? "seed | change | gap | end" : rawValue,
            effect: self == .capabilities
                ? "none" : self == .watch ? "boundedSubscription" : "cachedOrProviderRead")
    }
}
package struct Parameter: Codable, Sendable {
    package enum Kind: String, Codable, Sendable { case boolean, integer, cursor }
    package let name: String
    package let type: Kind
    package var minimum: Int?
    package var maximum: Int?
    package var defaultNumber: Int?
    package var defaultFlag: Bool?
    package var required = false
    var usage: String {
        if let minimum, let maximum { return "[--\(name) \(minimum)...\(maximum)]" }
        return type == .boolean ? "[--\(name)]" : "[--\(name) CURSOR]"
    }
}
package struct Descriptor: Codable, Sendable {
    package let id, summary: String
    package let requiresSession: Bool
    package let arguments: [Parameter]
    package let result, effect: String
}
package struct Request: Codable, Sendable, Equatable {
    package var schema: Int
    package let id: String
    package let action: Action
    package var fresh: Bool
    var reuse: Bool?
    package var bank: Int?
    package var limit: Int?
    package var seconds: Int?
    package var after: String?

    package init(_ action: Action, id: String = UUID().uuidString.lowercased()) {
        schema = 1
        self.id = id
        self.action = action
        fresh = false
    }
    package func validate() throws {
        guard schema == 1, UUID(uuidString: id) != nil,
            reuse == nil || (reuse == true && action != .watch),
            !fresh || (action != .watch && action != .capabilities),
            bank == nil || ((action == .status || action == .snapshot) && (bank == 1 || bank == 2)),
            action == .watch || (after == nil && limit == nil && seconds == nil),
            (1...1000).contains(limit ?? 20), (1...3600).contains(seconds ?? 30)
        else { throw Reason.protocolError }
        if let after {
            let parts = after.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil,
                let revision = UInt64(parts[1]), String(revision) == parts[1]
            else { throw Reason.protocolError }
        }
    }
    package static func parse(_ args: [String]) throws -> Self {
        guard let name = args.first, let action = Action(rawValue: name) else { throw Reason.unsupported }
        var request = Request(action)
        var seen = Set<String>()
        var rest = args.dropFirst()
        while let flag = rest.popFirst() {
            guard seen.insert(flag).inserted else { throw Reason.protocolError }
            switch flag {
            case "--json": break
            case "--fresh": request.fresh = true
            case "--after":
                guard let cursor = rest.popFirst(), cursor.utf8.count <= 60 else {
                    throw Reason.protocolError
                }
                request.after = cursor
            case "--bank", "--limit", "--seconds":
                guard let value = rest.popFirst(), let n = Int(value) else { throw Reason.protocolError }
                if flag == "--bank" {
                    request.bank = n
                } else if flag == "--limit" {
                    request.limit = n
                } else {
                    request.seconds = n
                }
            default: throw Reason.unsupported
            }
        }
        try request.validate()
        return request
    }
}

package enum Wire {
    package static let requestLimit = 768
    package static let responseLimit = 256 * 1024
    package static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    // Local requests use one canonical grammar. Unknown keys, duplicate keys, alternate spellings
    // and noncanonical encodings are never silently discarded by Decodable.
    package static func request(_ bytes: Data) throws -> Request {
        guard bytes.count <= requestLimit, bytes.first == 123, bytes.last == 125,
            !bytes.dropFirst().dropLast().contains(where: { $0 == 123 || $0 == 125 || $0 == 91 || $0 == 93 }),
            let request = try? JSONDecoder().decode(Request.self, from: bytes),
            try encode(request) == bytes
        else { throw Reason.protocolError }
        try request.validate()
        return request
    }
}

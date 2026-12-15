import DesktopCore
import Foundation
import LocalSystem

// Only content invariant under changes of audience, clock and request may be shared.
// Each cache is owned by one session. All reads have the same localReader profile in R1.
// Extend the key with the authorized scope and grant generation BEFORE adding another profile.
struct ViewContent: Codable {
    var focus: SpaceID?
    var displays: [Reply.Screen]?
    var banks: [Reply.Assignment] = []
    var workspaces: [Reply.Row]?
    var windows: [Reply.WindowRow]?

    func apply(to reply: inout Reply) {
        reply.focus = focus
        reply.displays = displays
        reply.banks = banks
        reply.workspaces = workspaces
        reply.windows = windows
    }
}

struct ProjectionCache {
    private struct Key: Hashable {
        let instances: Bool
        let bank: Int?
    }
    private var revision: UInt64?
    private var rolesCurrent = false
    private var content: [Key: Data] = [:]
    private(set) var hits = 0, builds = 0

    mutating func project(_ r: Request, from d: Desktop, event: Reply.Event?, at now: Tick) throws -> Data? {
        guard r.action == .status || r.action == .snapshot || event == .seed else { return nil }
        let current =
            d.state(.placement, at: now).quality == .verified
            && d.state(.topology, at: now).quality == .verified
        if revision != d.revision || current != rolesCurrent {
            content.removeAll(keepingCapacity: true)
            revision = d.revision
            rolesCurrent = current
        }
        let key = Key(instances: r.action == .snapshot, bank: r.bank)
        if let value = content[key] {
            hits += 1
            return value
        }
        builds += 1
        let bytes = try Wire.encode(Registry.content(r, desktop: d, at: now))
        if bytes.count <= Wire.responseLimit { content[key] = bytes }
        return bytes
    }
}

extension Wire {
    // One frame, one compact JSON header and optionally a second compact JSON value.
    // JSON strings escape LF. The public CLI still emits exactly one object per record.
    static func decodeReply(_ bytes: Data) throws -> Reply {
        let decoder = JSONDecoder()
        let cut = bytes.firstIndex(of: 10) ?? bytes.endIndex
        var reply = try decoder.decode(Reply.self, from: bytes[..<cut])
        let expectsView =
            reply.error == nil
            && (reply.action == .snapshot || reply.action == .status || reply.event == .seed)
        guard expectsView == (cut != bytes.endIndex) else { throw Reason.protocolError }
        if expectsView {
            let body = try decoder.decode(ViewContent.self, from: bytes[(cut + 1)...])
            let hasMembership =
                reply.fieldStates?.first(where: { $0.field == .membership })?.lastGoodRevision != nil
            guard (reply.action == .snapshot && hasMembership) == (body.windows != nil) else {
                throw Reason.protocolError
            }
            body.apply(to: &reply)
        }
        return reply
    }
}

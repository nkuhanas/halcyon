import Foundation

/// A small in-process projection. Peer identities never enter the bar
/// journal, diagnostics or control protocol. A working exit is not evidence
/// of the public address or the firewall policy seen by an external service.
package struct TunnelSample: Sendable {
    package let state: SystemReading.Tunnel
    package let starting: Bool
    package let readyToConnect: Bool
    package let selectedID: String?
    package let matches: Bool?

    private struct Status: Decodable {
        struct Exit: Decodable { let Online: Bool?; let ID: String? }
        struct Node: Decodable { let DNSName: String?; let ID: String?; let ExitNode: Bool? }
        let BackendState: String
        let ExitNodeStatus: Exit?
    }
    private struct Directory: Decodable { let Peer: [String: Status.Node] }

    package init(_ data: Data?, expected: String? = nil) {
        guard let data, data.count <= 2_097_152, let report = try? JSONDecoder().decode(Status.self, from: data) else {
            state = .unknown; starting = false; readyToConnect = false; selectedID = nil; matches = nil
            return
        }
        starting = report.BackendState == "Starting"
        readyToConnect = ["Running", "Stopped"].contains(report.BackendState)
        switch report.BackendState {
        case "Running":
            if let exit = report.ExitNodeStatus {
                state = exit.Online.map { $0 ? .exitOnline : .exitOffline } ?? .unknown
            } else { state = .connected }
        case "Stopped", "NeedsLogin", "NeedsMachineAuth", "NoState": state = .offline
        default: state = .unknown
        }
        selectedID = report.ExitNodeStatus?.ID
        guard let expected, let id = selectedID, !id.isEmpty,
              let peers = try? JSONDecoder().decode(Directory.self, from: data).Peer, peers.count <= 10_000 else { matches = nil; return }
        let candidates = peers.values.filter { $0.ID == id }
        guard candidates.count == 1, let node = candidates.first,
              node.ExitNode != false, let dns = node.DNSName, !dns.isEmpty else { matches = nil; return }
        matches = (dns.hasSuffix(".") ? String(dns.dropLast()) : dns).lowercased() == expected
    }
}

import DesktopCore

package struct ReadCost: Codable, Sendable {
    package var commands: Int = 0
    package var providerNs: Tick = 0
    package var elapsedNs: Tick = 0
    package init() {}
}

package enum SourceEvent: Codable, Sendable {
    case connected
    case invalidated
    case observation(Observation, ReadCost)
    case lost(Reason)
}

// Transfer a fresh port to the reactor. All I/O methods except stop must be
// nonblocking. A session detaches the port before stop, which owns final
// teardown and must return only after reaping the supervised child.
package protocol ObservationPort: AnyObject {
    var descriptor: Int32 { get }
    func subscribe() throws
    func request() throws
    func receive() throws -> [SourceEvent]
    func stop()
}

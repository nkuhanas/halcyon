import WorkspaceReports
import Darwin
import DesktopCore
import Foundation
import LocalSystem

private let limit = 8 * 1024 * 1024
private enum Operation: UInt8 {
    case read = 1
    case subscribe
}

package final class AeroSpacePort: ObservationPort {
    private let worker: Child
    private let pipe: Socket
    private var frames = Frames(limit: limit)
    package var descriptor: Int32 { pipe.fd }

    package init() throws {
        let (a, b) = try Socket.pair()
        pipe = a
        worker = try Child.worker(control: b)
        b.closeNow()
    }
    package func subscribe() throws { try issue(.subscribe) }
    package func request() throws { try issue(.read) }
    private func issue(_ command: Operation) throws {
        guard try pipe.send(Data([command.rawValue])) == 1 else { throw Reason.busy }
    }
    package func receive() throws -> [SourceEvent] {
        var events: [SourceEvent] = []
        if let bytes = try pipe.read() {
            try frames.append(bytes)
            while let payload = try frames.pop(kind: 2) {
                guard events.count < 128 else { throw Reason.outputLimit }
                events.append(try PropertyListDecoder().decode(SourceEvent.self, from: payload))
            }
        }
        return events
    }
    package func stop() {
        guard descriptor >= 0 else { return }
        // Half-close so the child sees EOF during reads. Give it a bounded chance to reap.
        _ = shutdown(descriptor, SHUT_WR)
        let deadline = monotonic() + 100 * ms
        var fd = [watches(descriptor)]
        while monotonic() < deadline {
            do {
                if try waitFor(&fd, until: deadline) == 0 { break }
                _ = try pipe.read()
            } catch { break }
        }
        pipe.closeNow()
        worker.stop()
    }
    deinit { stop() }
}

private struct Hint: Decodable {
    let _event: String
    let workspace: String?
    let windowId: UInt64?
}

private final class Subscription {
    let output: Socket
    let child: Child
    private var buffer = Data()
    private var initial: Set<String> = [
        "focus-changed", "focused-workspace-changed", "focused-monitor-changed",
    ]
    var ready: Bool { initial.isEmpty }
    private(set) var focus: FocusHint?

    init(_ tool: ValidatedTool) throws {
        let (read, write) = try Socket.pair()
        output = read
        child = try Child.command(.hints, tool: tool, output: write)
        write.closeNow()
    }
    // Discard app metadata. Only retain the most recent bounded focus hint in this worker.
    func drain() throws -> Bool {
        guard let bytes = try output.read() else { return false }
        buffer.append(bytes)
        var dirty = false
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[..<end]
            guard line.count <= Query.hints.size,
                let hint = try? JSONDecoder().decode(Hint.self, from: line),
                Query.hints.arguments.dropFirst().contains(hint._event)
            else { throw Reason.malformed }
            if hint._event == "focus-changed" || hint._event == "focused-workspace-changed" {
                guard let space = hint.workspace, (1...512).contains(space.utf8.count) else {
                    throw Reason.malformed
                }
                if hint._event == "focus-changed" || focus?.workspace != space {
                    focus = FocusHint(space, alias: hint.windowId, received: monotonic())
                }
            }
            if initial.remove(hint._event) == nil { dirty = true }
            buffer.removeSubrange(...end)
        }
        guard buffer.count <= Query.hints.size else { throw Reason.outputLimit }
        return dirty
    }
    deinit { child.stop() }
}

private final class Worker {
    let control: Socket
    let policy: DesktopPolicy
    private let salt = UUID().uuidString
    private var tool: ValidatedTool?
    private var subscription: Subscription?
    private var cost = ReadCost()
    private var dirty = false

    init(_ socket: Socket, _ policy: DesktopPolicy) {
        control = socket
        self.policy = policy
    }

    func emit(_ event: SourceEvent) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(event)
        guard data.count < limit else { throw Reason.outputLimit }
        try control.sendAll(Frames.encode(data, kind: 2), until: monotonic() + 300 * ms)
    }

    private func validated() throws -> ValidatedTool {
        if let tool {
            try tool.verify()
            return tool
        }
        let new = try ValidatedTool()
        tool = new
        return new
    }

    private func query(_ command: Query, _ deadline: Tick) throws -> Data {
        guard monotonic() < deadline else { throw Reason.timeout }
        let start = monotonic()
        defer { cost.providerNs += monotonic() - start }
        let (read, write) = try Socket.pair()
        let child = try Child.command(command, tool: validated(), output: write)
        cost.commands += 1
        write.closeNow()
        defer { child.stop() }
        var result = Data()
        while monotonic() < deadline {
            var descriptors = [watches(control.fd), watches(read.fd)]
            if let subscription { descriptors.append(watches(subscription.output.fd)) }
            guard try waitFor(&descriptors, until: deadline) > 0 else { break }
            // There can be no second command in flight. EOF is parent death/cancellation.
            if descriptors[0].revents != 0 { throw Reason.interrupted }
            if descriptors.count == 3 && descriptors[2].revents != 0 { try consumeHint() }
            if descriptors[1].revents != 0 {
                do {
                    guard let bytes = try read.read() else { continue }
                    guard result.count + bytes.count <= command.size else { throw Reason.outputLimit }
                    result.append(bytes)
                } catch Reason.disconnected {
                    guard let status = child.wait(until: min(deadline, monotonic() + 50 * ms)) else {
                        throw Reason.timeout
                    }
                    guard status == 0 else { throw Reason.unreachable }
                    return result
                }
            }
        }
        throw Reason.timeout
    }

    private func startSubscription(_ deadline: Tick) throws {
        let sub = try Subscription(validated())
        while !sub.ready {
            var descriptors = [watches(control.fd), watches(sub.output.fd)]
            guard monotonic() < deadline, try waitFor(&descriptors, until: deadline) > 0 else {
                throw Reason.timeout
            }
            if descriptors[0].revents != 0 { throw Reason.interrupted }
            if try sub.drain() { dirty = true }
        }
        subscription = sub
    }

    private func observation(start: Tick) throws -> Observation {
        let deadline = start + 1_250 * ms
        var r = Observation(failure: .unavailable)
        let reader = Normalizer(policy: policy, salt: salt)
        let host = Host()
        let v = try Normalizer.verifyVersion(query(.version, deadline))
        r.version = .value(v, at: start)
        // A finite read uses the same passive subscription and closes it at exit.
        if subscription == nil {
            let before = monotonic()
            try startSubscription(deadline)
            cost.commands += 1
            cost.providerNs += monotonic() - before
        }
        do {
            let t = monotonic()
            r.displays = .value(try host.panels(), at: t)
        } catch {
            r.displays = unavailable(error)
            return r
        }
        if let hint = subscription?.focus, let key = try? reader.name(hint.workspace) {
            let now = monotonic()
            r.focus = .reported(key.id, at: now, priorAge: now - hint.received, reason: .focusHint)
        }
        r.windows = .incomplete(.incompleteInventory)
        do {
            let sample = try Watcher(Publication.inputs())
            let order = try host.screenOrder()
            let builtIn = r.displays.value?.first(where: \.builtIn)?.token
            let note = try sample.project(screenCount: order.count,
                                          builtIn: builtIn.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 },
                                          live: try? host.windows())
            guard try host.screenOrder() == order else { throw Reason.inconsistentAssignment }
            try reader.reconcile(note, focus: subscription?.focus, at: monotonic(), platform: host, into: &r)
        } catch { r.placement = unavailable(error) }
        guard monotonic() < deadline else { throw Reason.timeout }
        return r
    }

    private func refresh() throws {
        let start = monotonic()
        cost = ReadCost()
        let report: Observation
        do { report = try Trace.stage("Provider") { try observation(start: start) } } catch {
            report = Observation(failure: error as? Reason ?? .malformed)
        }
        cost.elapsedNs = monotonic() - start
        if dirty {
            try emit(.invalidated)
            dirty = false
        }
        try emit(.observation(report, cost))
    }

    private func attach() throws {
        subscription = nil
        do {
            let deadline = monotonic() + 1_000 * ms
            _ = try Normalizer.verifyVersion(query(.version, deadline))
            try startSubscription(deadline)
            try emit(.connected)
        } catch {
            subscription = nil
            try emit(.lost(error as? Reason ?? .malformed))
        }
    }

    private func consumeHint() throws {
        do { if try subscription?.drain() == true { dirty = true } } catch {
            subscription = nil
            try emit(.lost(error as? Reason ?? .disconnected))
        }
    }

    func run() throws {
        while true {
            var descriptors = [watches(control.fd)]
            if let subscription { descriptors.append(watches(subscription.output.fd)) }
            try waitFor(&descriptors, until: nil)
            if descriptors.count == 2 && descriptors[1].revents != 0 {
                try consumeHint()
                if dirty {
                    try emit(.invalidated)
                    dirty = false
                }
            }
            if descriptors[0].revents != 0 {
                guard let bytes = try control.read(upTo: 1), let byte = bytes.first,
                    let op = Operation(rawValue: byte)
                else { return }
                switch op {
                case .read:
                    // This long-lived worker has no AppKit run loop to drain
                    // autoreleased screen and window metadata between samples.
                    try autoreleasepool { try refresh() }
                case .subscribe: try attach()
                }
            }
        }
    }
}

// Private child entry. A terminal invocation cannot select a target or supply a command.
package func supervisedReader(policy: DesktopPolicy) throws {
    guard getpgrp() == getpid() else { throw Reason.unauthorized }
    // Do not change file flags on an untrusted caller's stdin.
    try PeerIdentity().check(STDIN_FILENO, expectedParent: getppid())
    let socket = try Socket(STDIN_FILENO)
    let worker = Worker(socket, policy)
    do { try worker.run() } catch Reason.disconnected { return }
}

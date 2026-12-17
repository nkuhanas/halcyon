import BarSession
import Darwin
import Foundation

/// A single writer can reconnect to a replacement WM, but nothing previously
/// offered crosses that boundary. New key presses during a gap are refused.
@MainActor package final class KeyboardClient {
    private var session: RailStream<CommandResponse>?
    private var seat: CommandSeat?
    private var generation: UInt64 = 0
    private var profile: String?
    private var next: UInt64 = 0
    private var completed: UInt64 = 0
    private static let capacity: UInt64 = 12
    // Couple timestamps to the existing bounded sequence window. Never
    // enqueue a second task or a marker message to measure a key press.
    private var sent = [UInt64](repeating: 0, count: Int(KeyboardClient.capacity))
    private var connecting = false
    private var failures = 0
    private var retry: DispatchWorkItem?
    private var expiry: DispatchWorkItem?
    package var changed: (() -> Void)?
    package var admissionElapsed: ((UInt64) -> Void)?
    package var pending: UInt64 { next - completed }
    package var ready: Bool { seat != nil }
    package private(set) var admitted: UInt64 = 0
    package private(set) var refused: UInt64 = 0
    package private(set) var unknown: UInt64 = 0

    package init() {}

    package func start(profile name: String) {
        if profile != name { stop(); profile = name }
        if session == nil && !connecting { connect() }
    }

    package func stop() {
        profile = nil
        failures = 0
        disconnect()
    }

    private func disconnect() {
        generation &+= 1
        connecting = false
        session?.stop()
        session = nil
        retry?.cancel()
        retry = nil
        expiry?.cancel()
        expiry = nil
        let connected = seat != nil
        seat = nil
        unknown &+= pending
        sent = [UInt64](repeating: 0, count: Int(Self.capacity))
        completed = 0
        next = 0
        if connected { changed?() }
    }

    private func connect() {
        guard profile != nil, !connecting, session == nil else { return }
        retry?.cancel()
        retry = nil
        connecting = true
        let attempt = generation
        // Signature validation and lookup must never block event delivery.
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = try? KeyChannel.connect()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == attempt else {
                    if let fd { close(fd) }
                    return
                }
                self.connecting = false
                guard let fd else { self.lost(); return }
                self.session = RailStream(fd, lost: { [weak self] in self?.lost() }) { [weak self] in
                    self?.accept($0) == true
                }
                self.watch()
            }
        }
    }

    private func lost() {
        disconnect()
        guard profile != nil else { return }
        let backoff = [60, 120, 300, 650, 1200, 2500, 5000]
        let wait = backoff[min(failures, backoff.count - 1)]
        failures = min(backoff.count, failures + 1)
        let item = DispatchWorkItem { [weak self] in self?.connect() }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(wait), execute: item)
    }

    private func watch() {
        if expiry != nil { return }
        let attempt = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == attempt else { return }
            self.expiry = nil
            if self.seat == nil || self.completed < self.next { self.lost() }
        }
        expiry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
    }

    private func accept(_ response: CommandResponse) -> Bool {
        switch response {
        case .welcome(let value):
            guard seat == nil, value.profile == profile else { return false }
            seat = value
            failures = 0
        case .admitted(let number):
            guard seat != nil, completed < next, number == completed + 1 else { return false }
            completed += 1
            admitted &+= 1
            let slot = Int(number % Self.capacity)
            let start = sent[slot], end = KeyChannel.now
            sent[slot] = 0
            if start <= end { admissionElapsed?(end - start) }
        case .refused(let number):
            guard seat != nil, completed < next, number == completed + 1 else { return false }
            completed += 1
            sent[Int(number % Self.capacity)] = 0
            refused &+= 1
        }
        if completed == next { expiry?.cancel(); expiry = nil }
        changed?()
        return true
    }

    package func send(_ route: String, foreground: pid_t, now: UInt64) {
        guard let seat, let session, pending < Self.capacity, next < UInt64.max else {
            refused &+= 1
            changed?()
            return
        }
        next += 1
        sent[Int(next % Self.capacity)] = now
        watch()
        session.send(OwnerCommand(seat, sequence: next, sent: now, route: route, foreground: foreground))
        if pending == 1 { changed?() }
    }
}

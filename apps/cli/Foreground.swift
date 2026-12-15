import AeroSpaceReader
import Darwin
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Observer

enum Foreground {
    static func run(policy: DesktopPolicy, directory: Directory, json: Bool) throws {
        let parent = getppid()
        guard parent > 1, isatty(STDIN_FILENO) == 0 || tcgetpgrp(STDIN_FILENO) == getpgrp() else {
            throw Reason.contextChanged
        }
        let control = try SessionControl()
        let signals = [SIGHUP, SIGINT, SIGTERM, SIGQUIT].map { number in
            _ = signal(number, SIG_IGN)
            let trigger = DispatchSource.makeSignalSource(signal: number, queue: .global())
            trigger.setEventHandler { control.stop() }
            trigger.activate()
            return trigger
        }
        let lifetime = DispatchSource.makeProcessSource(
            identifier: parent, eventMask: .exit, queue: .global())
        lifetime.setEventHandler { control.stop() }
        lifetime.activate()
        defer {
            lifetime.cancel()
            for trigger in signals { trigger.cancel() }
        }
        guard parent == getppid() else { throw Reason.contextChanged }
        let session = ObservationSession(policy: policy, control: control, makePort: { try AeroSpacePort() })
        let report = try session.run(in: directory) {
            let message =
                json
                ? #"{"schema":1,"session":"ready","mode":"readOnly"}"#
                : "Halcyon · observing · read only · Ctrl-C to stop"
            try FileHandle.standardOutput.write(contentsOf: Data((message + "\n").utf8))
        }
        if json {
            struct Summary: Encodable {
                let schema = 1
                let session = "stopped"
                let health: Health
            }
            var data = try Wire.encode(Summary(health: report))
            data.append(10)
            try FileHandle.standardOutput.write(contentsOf: data)
        } else {
            print("Halcyon · stopped · \(report.operations.unresolved) unresolved")
        }
    }
}

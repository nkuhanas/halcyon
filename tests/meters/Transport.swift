import BarTrial
import Darwin
import Foundation

extension MeterChecks {
    // Exercise the production reader and reaper against disposable direct
    // children. The live SketchyBar launcher has no test path override.
    static func transport() throws {
        let cases: [(String, String?, BarError?)] = [
            ("/usr/bin/printf", "ok", nil),
            ("/usr/bin/false", nil, .failed),
            ("/usr/bin/yes", "oversized", .invalid),
            ("/bin/sleep", "5", .timeout)
        ]
        for (path, argument, expected) in cases {
            var pipeEnds: [Int32] = [-1, -1]
            try check(pipe(&pipeEnds) == 0, "fixture pipe")
            defer {
                close(pipeEnds[0])
                if pipeEnds[1] >= 0 { close(pipeEnds[1]) }
            }
            try check(fcntl(pipeEnds[0], F_SETFL, O_NONBLOCK) == 0, "nonblocking test pipe")
            var actions: posix_spawn_file_actions_t?
            try check(posix_spawn_file_actions_init(&actions) == 0, "fixture spawn actions")
            defer { posix_spawn_file_actions_destroy(&actions) }
            try check(posix_spawn_file_actions_adddup2(&actions, pipeEnds[1], STDOUT_FILENO) == 0
                      && posix_spawn_file_actions_addclose(&actions, pipeEnds[0]) == 0
                      && posix_spawn_file_actions_addclose(&actions, pipeEnds[1]) == 0, "fixture stdout")
            var argv = [strdup(path), argument.flatMap { strdup($0) }, nil]
            defer { for pointer in argv { free(pointer) } }
            var pid: pid_t = 0
            let result = posix_spawn(&pid, path, &actions, nil, &argv, nil)
            try check(result == 0 && pid > 1, "fixture spawn")
            close(pipeEnds[1])
            pipeEnds[1] = -1
            let deadline = SketchyBar.now + (expected == .timeout ? 100_000_000 : 2_000_000_000)
            var errorSeen: BarError?
            var output = Data()
            do {
                output = try SketchyBar.collect(pid: pid, source: pipeEnds[0], deadline: deadline)
            } catch let error as BarError { errorSeen = error }
            var status: Int32 = 0
            let reaped = waitpid(pid, &status, WNOHANG)
            let gone = reaped == -1 && errno == ECHILD
            if reaped == 0 {
                kill(pid, SIGKILL)
                waitpid(pid, &status, 0)
            }
            try check(gone, "unreaped fixture \(path)")
            try check(errorSeen == expected, "unexpected collector result \(path)")
            if expected == nil { try check(output == Data("ok".utf8), "lost reply") }
            if expected == .timeout {
                try check(SketchyBar.now < deadline + 1_000_000_000, "stalled client delayed recovery")
            }
        }
        print("PASS · bounded replies, nonzero exit, oversize and stalled child reaped")
    }
}

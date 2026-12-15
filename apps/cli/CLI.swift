import AeroSpaceReader
import Darwin
import DesktopCore
import Foundation
import LocalSystem
import Observer

@main struct CLI {
    static func main() {
        umask(0o077)
        _ = signal(SIGPIPE, SIG_IGN)
        let args = Array(CommandLine.arguments.dropFirst())
        let json = args.contains("--json")
        if args == ["--help"] || args == ["-h"] {
            print(
                """
                halcyon capabilities [--json]
                halcyon status|snapshot [--bank 1|2] [--fresh] [--json]
                halcyon health|explain [--fresh] [--json]
                halcyon observe [--json]
                halcyon batch --json    (one JSON argument array per line, active observer required)
                halcyon watch [--after CURSOR] [--limit 1...1000] [--seconds 1...3600] [--json]
                """)
            return
        }
        do {
            let policy = try Profile.load()
            if args == ["--observation-worker"] {
                try supervisedReader(policy: policy)
                return
            }
            let observe = args == ["observe"] || args == ["observe", "--json"]
            let batch = args == ["batch", "--json"]
            let request = observe || batch ? nil : try Request.parse(args)
            let directory = try Directory()
            var failed = false
            try withExtendedLifetime(directory) {
                let owner = try directory.claim()
                if batch {
                    guard !owner else { throw Reason.noSession }
                    failed = try !Batch.run(via: directory)
                    return
                }
                guard let request else {
                    guard owner else { throw Reason.alreadyRunning }
                    try Foreground.run(policy: policy, directory: directory, json: json)
                    return
                }
                if owner {
                    try directory.clearStale()
                    let response = try OneShot.run(request, policy: policy, makePort: { try AeroSpacePort() })
                    try response.write(json: json)
                } else {
                    try Client.run(request, via: directory) { response in
                        try response.write(json: json)
                        failed = response.error != nil
                    }
                }
            }
            if failed { exit(1) }
        } catch {
            let reason = error as? Reason ?? .unavailable
            if json {
                print("{\"schema\":1,\"error\":\"\(reason.rawValue)\"}")
            } else {
                FileHandle.standardError.write(Data("halcyon: \(reason.rawValue)\n".utf8))
            }
            exit(1)
        }
    }
}

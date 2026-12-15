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
            let request = try Request.parse(args)
            let directory = try Directory()
            try withExtendedLifetime(directory) {
                guard try directory.claim() else { throw Reason.busy }
                try directory.clearStale()
                let response = try OneShot.run(request, policy: policy, makePort: { try AeroSpacePort() })
                try response.write(json: json)
            }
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

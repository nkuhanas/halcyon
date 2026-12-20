import Darwin
import Foundation
import Operations
import Scopes

// halcyond: this machine's operations daemon (D57). Modes:
//   serve                  the LaunchAgent's daemon
//   runner <folder>        one attempt's runner, started by serve
//   hook <session>         Claude hook events for a session (stdin), never blocks the agent
//   statusline <session>   records Claude's rate limits, then prints the owner's own statusline
//   tmux-closed <session>  the Halcyon tmux server's session-closed hook
//   tmux-conf              writes the tmux server's config and prints its path, for its LaunchAgent
//   restore <snapshot>     with halcyond stopped
//   connect                bridges stdio to the socket, for `ssh <machine> halcyond connect`
//   version

let arguments = Array(CommandLine.arguments.dropFirst())
let settings = (try? ScopeMachine.load(home: URL(filePath: System.home), hostname: ScopeMachine.localHostname))?.settings
    ?? URL(filePath: System.home).appending(path: "Library/Application Support/Halcyon/Agents")

func stdinData() -> Data { FileHandle.standardInput.readDataToEndOfFile() }

func notify(_ method: String, _ params: [String: Any]) {
    _ = try? WireClient(socket: Wire.socket(settings), timeout: 3).call(method, params)
}

MainActor.assumeIsolated {
    do {
        switch arguments.first ?? "serve" {
        case "serve":
            try Daemon().serve()
        case "runner":
            guard arguments.count == 2 else { throw Failure("usage: halcyond runner <attempt folder>") }
            let runner = try Runner(URL(filePath: arguments[1], directoryHint: .isDirectory))
            do { try runner.start() } catch {
                try? writeJSON(["outcome": "launch-failed", "error": "\(error)", "at": Date().timeIntervalSince1970],
                               URL(filePath: arguments[1]).appending(path: "exit.json"))
                exit(1)
            }
            dispatchMain()
        case "hook":
            let input = (try? JSONSerialization.jsonObject(with: stdinData())) as? [String: Any] ?? [:]
            if arguments.count == 2 { notify("session.hook", ["session": arguments[1], "event": input]) }
        case "statusline":
            let data = stdinData()
            let input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if arguments.count == 2 { notify("session.statusline", ["session": arguments[1], "input": input]) }
            // Pass the line on to the owner's own statusline, if they have one.
            let folder = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? System.home + "/.claude"
            if let command = (readJSON(URL(filePath: folder + "/settings.json"))?["statusLine"] as? [String: Any])?["command"] as? String,
               !command.contains("halcyond statusline") {
                print(try System.run(["/bin/sh", "-c", command], input: data).out, terminator: "")
            }
        case "tmux-conf":
            let daemon = try Daemon()
            try daemon.writeTmuxConf()
            print(daemon.tmuxConf.path)
        case "tmux-closed":
            if arguments.count == 2 { notify("session.closed", ["session": arguments[1]]) }
        case "restore":
            guard arguments.count == 2 else { throw Failure("usage: halcyond restore <snapshot folder>") }
            try restore(arguments[1])
        case "connect":
            let client = try WireClient(socket: Wire.socket(settings))
            print(jsonText(client.hello))
            while let line = readLine() {
                guard let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                      let method = request["method"] as? String else { continue }
                do {
                    print(jsonText(["id": request["id"] ?? NSNull(), "result": try client.call(method, request["params"] as? [String: Any] ?? [:])]))
                } catch {
                    print(jsonText(["id": request["id"] ?? NSNull(), "error": ["message": "\(error)"]]))
                }
                fflush(stdout)
            }
        case "version":
            print("halcyond \(Daemon.version) protocol \(Wire.version)")
        default:
            throw Failure("usage: halcyond serve | runner <folder> | hook <session> | statusline <session> | restore <snapshot> | connect | version")
        }
    } catch {
        FileHandle.standardError.write(Data("halcyond: \(error)\n".utf8))
        exit(2)
    }
}

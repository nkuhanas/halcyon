import AppWorkflows
import FileSession
import Foundation
import HalcyonAppearance

struct Failure: Error {
    let check: String
    init(_ message: String) { check = message }
}

func require(_ check: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !check() { throw Failure(message) }
}

@main struct Checks {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 2, args[0] == "palette", let theme = DesktopTheme(rawValue: args[1]) {
                print(YaziPalette.toml(theme), terminator: "")
            } else if let command = args.first, ["scratch-read", "scratch-reveal", "scratch-theme"].contains(command) {
                try Scratch.run(args)
            } else if args.isEmpty {
                try offline()
            } else { throw Failure("unknown qualification mode") }
        } catch let error as Failure {
            print("Files checks failed · \(error.check)")
            exit(1)
        } catch let error as FileIssue {
            print("Files checks failed · \(error.rawValue)")
            exit(1)
        } catch {
            print("Files checks failed · \(type(of: error))")
            exit(1)
        }
    }

    static func offline() throws {
        try Offline.task()
    }
}

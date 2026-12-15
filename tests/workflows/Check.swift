import AppWorkflows
import DesktopCore
import Foundation

struct Failure: Error { let message: String }

func expect(_ condition: @autoclosure () throws -> Bool, _ why: String, line: Int = #line) throws {
    if try !condition() { throw Failure(message: "L\(line) · \(why)") }
}

@main
enum Checks {
    static func main() {
        do {
            try files()
            try terminals()
            try panes()
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }
}

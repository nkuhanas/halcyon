import Darwin
import WindowSession

@main
enum WindowManager {
    @MainActor static func main() {
        exit(WindowSession.run(Array(CommandLine.arguments.dropFirst())))
    }
}

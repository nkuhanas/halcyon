import DesktopPresentation
import Foundation
import HalcyonActivity

@main
enum DesktopPreviewMain {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            if arguments == ["--window"] {
                Activity.start(.preview)
                PreviewWindow.launch()
            } else if arguments.first == "--render", arguments.count <= 2 {
                try Headless.render(to: arguments.count == 2 ? arguments[1] : ".build/preview")
            } else if arguments.first == "--render-shadow", arguments.count <= 2 {
                let path = arguments.count == 2 ? arguments[1] : ".build/preview-shadow"
                try Checks.renderShadow(to: URL(fileURLWithPath: path, isDirectory: true))
            } else if arguments.first == "--render-themes", arguments.count == 2 {
                try Checks.themes(to: arguments[1])
            } else if arguments == ["--verify"] {
                try Checks.themes()
                try Checks.run()
                try Checks.verifyShadow()
            } else if arguments == ["--retention"] {
                try Measurements.idle(seconds: 1, batches: 10)
            } else if arguments == ["--profile"] {
                try Measurements.profile()
            } else if arguments == ["--benchmark"] {
                try Measurements.benchmark()
            } else if arguments.count == 2, ["--idle", "--paced"].contains(arguments[0]),
                let seconds = Int(arguments[1]), (1...3600).contains(seconds)
            {
                if arguments[0] == "--idle" { try Measurements.idle(seconds: seconds) }
                else { try Measurements.paced(seconds: seconds) }
            } else {
                print("usage: halcyon-preview --window | --verify | --render [DIRECTORY] | --render-shadow [DIRECTORY] | --render-themes DIRECTORY | --profile | --benchmark | --retention | --idle SECONDS | --paced SECONDS")
                if !arguments.isEmpty { exit(64) }
            }
        } catch {
            FileHandle.standardError.write(Data("Preview failed: \(error)\n".utf8))
            exit(1)
        }
    }
}

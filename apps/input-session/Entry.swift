import AppKit
import ApplicationServices
import DesktopProfile
import ClipboardServices
import SuiteLink
import SuiteModel
import Foundation
import PointerPolicy
import KeyboardSession

@MainActor
package enum InputMain {
    private static func printJSON(_ result: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }

    private struct Summary: Encodable {
        let power: PowerReading
        let system: SystemReading
        let clipboard: ClipboardReading
    }

    private static var installed: Bool { installedBundle && getppid() == 1 }

    private static var installedBundle: Bool {
        let app = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Halcyon Input.app")
        return getuid() != 0 && getuid() == geteuid()
            && Bundle.main.bundleIdentifier == "io.halcyon.input"
            && Bundle.main.bundleURL.path == app.path && app.resolvingSymlinksInPath().path == app.path
    }

    package static func run() {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            switch args {
            case ["--help"]:
                print("Halcyon Input\n--inspect    read-only device coverage\n--status     last local receipt\n--verify     compare configured tuning with the active driver\n--keyboard-status    keyboard health and aggregate command counts\n--keyboard-bypass    return to ordinary keys\n--suite-status    read-only power, system and clipboard health\n--copy-files    publish NUL-separated absolute paths from stdin")
            case ["--suite-status"]:
                guard installedBundle else { exit(77) }
                let revision = try ProfileSnapshot.current().revision
                let machine = try ServiceClient.machine(.status, revision: revision)
                let shelf = try ServiceClient.clipboard(.status, revision: revision)
                // Status never requests history or the names of startup apps.
                try printJSON(Summary(power: machine.power, system: machine.system, clipboard: shelf))
            case ["--copy-files"]:
                guard installedBundle else { exit(77) }
                guard isatty(STDIN_FILENO) == 0, let paths = Board.paths(try Board.readPaths(STDIN_FILENO)) else {
                    exit(64)
                }
                let receipt = try ServiceClient.clipboard(.files(paths), revision: ProfileSnapshot.current().revision)
                guard receipt.fileResult == .confirmed else { exit(3) }
            case ["--inspect"]:
                let inventory = try Hardware().inventory
                let types: [PointerDevice.Kind] = [.usbMouse, .bluetoothMouse, .builtInTrackpad]
                let counts = Dictionary(uniqueKeysWithValues: types.map { kind in
                    (kind.rawValue, inventory.filter { $0.device.kind == kind }.count)
                })
                try printJSON(counts)
            case ["--verify"]:
                guard installedBundle else { exit(77) }
                let profile = try ProfileSnapshot.current().profile
                let settings = try PointerStore.installed.read(profile.id, defaults: profile.pointers ?? [])
                try printJSON(Hardware().inspect(settings))
            case ["--status"]:
                guard let report = PointerStore.installed.status() else { exit(3) }
                try printJSON(report)
            case let args where args.count == 2 && args.first == "--assess":
                guard installed, let token = UUID(uuidString: args[1]), token.uuidString == args[1] else { exit(77) }
                _ = umask(0o077)
                // A tiny process may exit before Launch Services has even
                // acknowledged it. Complete the app handshake before replying.
                let app = NSApplication.shared
                app.setActivationPolicy(.prohibited)
                app.finishLaunching()
                // Launched via Launch Services in its own TCC context. No
                // accessibility request, scheduled tap or property setters.
                let result = ["access": AXIsProcessTrusted(), "sender": ScrollFilter().supported,
                              "tap": ScrollFilter.preflight(), "keyboard": KeyboardEntry.assess()]
                let url = PointerStore.installed.folder.appendingPathComponent("access-" + token.uuidString + ".json")
                try JSONEncoder().encode(result).write(to: url, options: .atomic)
            case [], ["--login"]:
                guard installed, try ProfileSnapshot.current().profile.pointers != nil else { exit(77) }
                try Service().run()
            case let arguments where arguments.count == 1 && installedBundle:
                try KeyboardEntry.run(arguments[0])
            default: exit(64)
            }
        } catch {
            FileHandle.standardError.write(Data("Halcyon Input could not confirm its local state.\n".utf8))
            exit(1)
        }
    }
}

import AppWorkflows
import FileSession
import Foundation
import HalcyonAppearance

/// Only reachable in the qualification executable. The coordinator owns
/// both PTYs, the socket and their hidden scratch home. No live-tab selector.
enum Scratch {
    private static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    static func run(_ args: [String]) throws {
        guard args.count == 7,
              let one = pid_t(args[2]), let marker = UUID(uuidString: args[3]),
              let two = pid_t(args[4]), let other = UUID(uuidString: args[5]),
              one != two, marker != other,
              let theme = DesktopTheme(rawValue: args[6]) else { throw Failure("scratch arguments") }
        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let primary = try YaziClient.scratch(root: root, pid: one, id: 881, marker: marker)
        let secondary = try YaziClient.scratch(root: root, pid: two, id: 882, marker: other)
        try YaziClient.checkTools()
        let clients = [primary, secondary]
        let folder = root.appendingPathComponent("In tray, 凪", isDirectory: true)
        let name = "2 · 桜 report, final.txt"
        let target = try FileTarget(folder.appendingPathComponent(name), reveal: true)
        try require(target.parent == folder.path, "literal parent")
        let start = now
        let deadline = start + 1_800_000_000
        if args[0] == "scratch-theme" {
            for client in clients { try client.reload(theme: theme.rawValue, until: deadline) }
            print("Yazi · two independent theme readbacks · \(theme.name) · tabs intact")
            return
        }
        let before = try DesktopEvidence.witness()
        let cuts = try [primary.read(name: name, until: deadline), secondary.read(until: deadline)]
        let folders = ["In tray, 凪", "Other tab", "Decoy", "Other receiver"]
        var identities: Set<UInt64> = []
        var lifetimes: [FileTarget] = []
        for (index, cut) in cuts.enumerated() {
            try require(cut.tabs.count == 2 && cut.index == 1 && cut.idle && cut.palette == theme.rawValue, "idle pair")
            for (tabIndex, tab) in cut.tabs.enumerated() {
                let i = index * 2 + tabIndex
                let path = root.appendingPathComponent(folders[i]).path
                let first = path + "/1.txt"
                try require(tab.loaded && tab.count == 2 && tab.row == 0 && tab.cwd == path && tab.hover == first,
                            "four complete tab observations")
                try require(tab.selection == (i == 0 ? [first] : []), "initial selected row")
                for entry in [first, path + "/" + name] {
                    var info = stat()
                    try require(lstat(entry, &info) == 0 && info.st_uid == getuid() &&
                                info.st_mode & S_IFMT == S_IFREG && identities.insert(info.st_ino).inserted,
                                "independent file identities")
                    lifetimes.append(try FileTarget(URL(fileURLWithPath: entry), reveal: true))
                }
            }
        }
        try require(cuts[0].targetRow == 2, "freshly loaded second row")
        let files = lifetimes
        var peer = try RevealPeer(clients: clients, cuts: cuts, target: target, deadline: deadline,
                                  witness: before) {
            guard files.allSatisfy({ $0.current() }) else { throw Failure("file changed") }
            return try DesktopEvidence.witness()
        }
        if args[0] == "scratch-read" {
            _ = try peer.snapshot()
            try require(peer.writes == 0 && peer.checked == cuts, "read-only resurvey")
            print("Preflight · four loaded tabs · eight distinct files · row 1 selected · zero reveals")
            return
        }
        let result = peer.run()
        switch result {
        case .refused(let reason): throw Failure("refused · \(reason.rawValue) · \(peer.writes) attempts")
        case .effectUnknown(let reason): throw Failure("effectUnknown · \(reason.rawValue) · do not replay")
        case .verified: break
        }
        let ms = Double(now - start) / 1_000_000
        try require(peer.writes == 1 && peer.reads == 6 && peer.checked[0].active.row == 1
                    && peer.checked[0].active.hover == folder.appendingPathComponent(name).path
                    && peer.checked[0].active.selection == cuts[0].active.selection
                    && peer.checked[0].tabs[1] == cuts[0].tabs[1] && peer.checked[1] == cuts[1],
                    "single reveal and no decoy or selection changes")
        try require(try DesktopEvidence.witness() == before && files.allSatisfy { $0.current() }, "attention and clipboard")
        print(String(format: "Verified · 1 reveal · 8 surveys · 3 decoys untouched · selection, clipboard and focus intact · %.2f ms", ms))
    }
}

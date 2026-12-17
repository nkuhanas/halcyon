import DesktopProfile
import Foundation
import HalcyonAppearance

/// Yazi loads this file over its own defaults. All coordinates come from
/// HalcyonAppearance. The terminal keeps its transparency in the dark themes.
package enum YaziPalette {
    package static func toml(_ theme: DesktopTheme) -> String {
        func hex(_ value: UInt32) -> String { String(format: "#%06x", value & 0xff_ffff) }
        let c = theme.colors
        let bg = theme == .ivory ? hex(c.base) : "reset"
        let text = hex(c.text), dim = hex(c.dim), muted = hex(c.subtle)
        let ink = hex(c.crust), surface = hex(c.pill), hover = hex(c.selection)
        let blue = hex(c.blue), link = hex(c.lavender), green = hex(c.green)
        let yellow = hex(c.yellow), red = hex(c.red)
        return """
        # Halcyon · \(theme.name) · generated from the active desktop palette
        [halcyon]
        palette = "\(theme.rawValue)"

        [app]
        overall = { fg = "\(text)", bg = "\(bg)" }

        [mgr]
        cwd = { fg = "\(green)", bold = true }
        border_style = { fg = "\(dim)" }
        find_keyword = { fg = "\(yellow)", bold = true, underline = true }
        find_position = { fg = "\(green)", bold = true }
        symlink_target = { fg = "\(muted)", italic = true }
        marker_copied = { fg = "\(green)", bg = "\(green)" }
        marker_cut = { fg = "\(red)", bg = "\(red)" }
        marker_marked = { fg = "\(blue)", bg = "\(blue)" }
        marker_selected = { fg = "\(yellow)", bg = "\(yellow)" }
        count_copied = { fg = "\(ink)", bg = "\(green)" }
        count_cut = { fg = "\(ink)", bg = "\(red)" }
        count_selected = { fg = "\(ink)", bg = "\(yellow)" }

        [tabs]
        active = { fg = "\(ink)", bg = "\(green)", bold = true }
        inactive = { fg = "\(muted)", bg = "\(surface)" }

        [mode]
        normal_main = { fg = "\(ink)", bg = "\(blue)", bold = true }
        normal_alt = { fg = "\(link)", bg = "\(surface)" }
        select_main = { fg = "\(ink)", bg = "\(yellow)", bold = true }
        select_alt = { fg = "\(yellow)", bg = "\(surface)" }
        unset_main = { fg = "\(ink)", bg = "\(red)", bold = true }
        unset_alt = { fg = "\(red)", bg = "\(surface)" }

        [indicator]
        parent = { fg = "\(blue)", bg = "\(hover)" }
        current = { fg = "\(ink)", bg = "\(green)", bold = true }
        preview = { fg = "\(green)", underline = true }

        [status]
        overall = { fg = "\(text)", bg = "\(bg)" }
        perm_sep = { fg = "\(dim)" }
        perm_type = { fg = "\(blue)" }
        perm_read = { fg = "\(green)" }
        perm_write = { fg = "\(red)" }
        perm_exec = { fg = "\(yellow)" }
        progress_label = { fg = "\(text)", bold = true }
        progress_normal = { fg = "\(green)", bg = "\(surface)" }
        progress_error = { fg = "\(red)", bg = "\(surface)" }

        [which]
        border = { fg = "\(dim)" }
        mask = { bg = "\(surface)" }
        cand = { fg = "\(green)" }
        rest = { fg = "\(muted)" }
        desc = { fg = "\(link)" }
        separator_style = { fg = "\(dim)" }

        [confirm]
        border = { fg = "\(yellow)" }
        title = { fg = "\(yellow)", bold = true }
        body = { fg = "\(text)" }
        list = { fg = "\(link)" }
        btn_yes = { fg = "\(ink)", bg = "\(red)", bold = true }
        btn_no = { fg = "\(text)" }

        [spot]
        border = { fg = "\(dim)" }
        title = { fg = "\(green)" }
        tbl_col = { fg = "\(blue)" }
        tbl_cell = { fg = "\(ink)", bg = "\(green)" }

        [notify]
        title_info = { fg = "\(green)" }
        title_warn = { fg = "\(yellow)" }
        title_error = { fg = "\(red)" }

        [pick]
        border = { fg = "\(dim)" }
        active = { fg = "\(green)", bold = true }
        inactive = { fg = "\(text)" }

        [input]
        border = { fg = "\(blue)" }
        title = { fg = "\(green)" }
        value = { fg = "\(text)" }
        selected = { fg = "\(ink)", bg = "\(green)" }

        [cmp]
        border = { fg = "\(dim)" }
        active = { fg = "\(ink)", bg = "\(green)" }
        inactive = { fg = "\(text)" }

        [tasks]
        border = { fg = "\(dim)" }
        title = { fg = "\(green)" }
        hovered = { fg = "\(ink)", bg = "\(blue)" }

        [help]
        border = { fg = "\(dim)" }
        chord = { fg = "\(green)", bold = true }
        action = { fg = "\(blue)" }
        hovered = { fg = "\(text)", bg = "\(hover)" }

        [git]
        ignored = { fg = "\(dim)" }
        untracked = { fg = "\(link)" }
        unstaged = { fg = "\(yellow)" }
        staged = { fg = "\(green)" }
        added = { fg = "\(green)" }
        deleted = { fg = "\(red)" }
        updated = { fg = "\(yellow)" }

        [filetype]
        rules = [
          { mime = "vfs/{absent,stale}", fg = "\(dim)" },
          { url = "*", is = "orphan", fg = "\(red)", italic = true },
          { url = "*", is = "dummy", fg = "\(red)" },
          { url = "*/", is = "dummy", fg = "\(red)" },
          { url = "*/", fg = "\(blue)", bold = true },
          { url = "*", is = "exec", fg = "\(green)" },
          { mime = "**/image/*", fg = "\(yellow)" },
          { mime = "**/{audio,video}/*", fg = "\(link)" },
          { mime = "**/application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}", fg = "\(red)" },
          { mime = "**/application/{pdf,doc,rtf}", fg = "\(green)" },
          { url = "*", fg = "\(text)" }
        ]

        """
    }
}

/// A separate config root leaves the user's theme, plugins and tracked
/// dotfiles alone. Never overwrite a user file or follow an output symlink.
package struct YaziOverlay: Sendable {
    package let root: URL
    private let source: URL
    private let base: URL
    private static let links = ["init.lua", "keymap.toml", "vfs.toml", "yazi.toml", "plugins", "flavors"]

    package init(home: URL, profile: String) {
        source = home.appendingPathComponent(".config/yazi")
        base = home.appendingPathComponent("Library/Application Support/Halcyon/Files")
        root = base.appendingPathComponent(ProfileSnapshot.digest(Data(profile.utf8)))
    }

    @discardableResult
    package func install(_ theme: DesktopTheme) throws -> Bool {
        try PrivateStore.ensure(base)
        try PrivateStore.ensure(root)
        let lock = try PrivateStore.lock(base, name: "palette", wait: 250_000_000)
        defer { close(lock) }
        let fm = FileManager.default
        for name in Self.links {
            let path = root.appendingPathComponent(name).path
            let original = source.appendingPathComponent(name).path
            if (try? fm.destinationOfSymbolicLink(atPath: path)) == original { continue }
            guard symlink(original, path) == 0 else { throw FileIssue.storage }
        }
        let file = root.appendingPathComponent("theme.toml")
        let data = Data(YaziPalette.toml(theme).utf8)
        let changed = PrivateStore.read(file, limit: 32_768) != data
        if changed { try PrivateStore.write(data, to: file) }
        let current = base.appendingPathComponent("Current")
        if (try? fm.destinationOfSymbolicLink(atPath: current.path)) != root.lastPathComponent {
            let link = base.appendingPathComponent(UUID().uuidString)
            guard symlink(root.lastPathComponent, link.path) == 0 else { throw FileIssue.storage }
            defer { unlink(link.path) }
            var info = stat()
            guard (lstat(current.path, &info) != 0 && errno == ENOENT) || (info.st_mode & S_IFMT == S_IFLNK),
                  rename(link.path, current.path) == 0 else { throw FileIssue.storage }
        }
        return changed
    }
}

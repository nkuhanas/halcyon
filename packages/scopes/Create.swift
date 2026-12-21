import Foundation

package enum ScopeCreation {
    /// Builds the scope in a hidden sibling folder and moves it into place only after its first commit,
    /// so a failure leaves nothing behind. Never creates a remote repository and never pushes.
    /// With `machineScope`, the scope is the machine's own, `<root>/<hostname>`, and `slug` must be the hostname.
    /// With `in`, the scope is `<folder>/<slug>` in a folder the owner chose, which must exist.
    package static func create(slug: String, context: String, remote: String?, machine: ScopeMachine,
                               now: Date, git: GitRunner, machineScope: Bool = false, in chosen: URL? = nil) throws -> URL {
        if machineScope, machine.machineScope?.lastPathComponent != slug {
            throw ScopeError("The machine scope is named after the host: \(machine.hostname)")
        }
        guard ScopeName.valid(slug, limit: 64) else {
            throw ScopeError("A scope name is up to 64 lowercase letters, digits and single hyphens")
        }
        if let remote, remote.isEmpty || remote.hasPrefix("-") || remote.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }) { throw ScopeError("The remote must be a single URL or path") }
        guard try ScopeRegistry.contexts(machine)[context] != nil else {
            throw ScopeError("No Context \(context). Create it with `halcyon context new \(context)`")
        }
        let manager = FileManager.default
        if let chosen, !ScopeDiscovery.directory(chosen) { throw ScopeError("\(chosen.path) is not a folder") }
        if chosen == nil, !ScopeDiscovery.directory(machine.root) {
            #if os(macOS)
            try manager.createDirectory(at: machine.root, withIntermediateDirectories: true)
            #else
            throw ScopeError("\(machine.root.path) is missing. Create it once with "
                             + "`sudo install -d -o \"$USER\" -m 0755 \(machine.root.path)`. Halcyon never runs sudo")
            #endif
        }
        let parent = chosen ?? (machineScope ? machine.root : machine.root.appending(path: "scopes", directoryHint: .isDirectory))
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let target = parent.appending(path: slug, directoryHint: .isDirectory)
        guard !manager.fileExists(atPath: target.path) else { throw ScopeError("\(target.path) already exists") }
        let staging = parent.appending(path: ".\(slug).creating-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            let stamp = ScopeTemplates.stamp(now)
            try manager.createDirectory(at: staging.appending(path: "deltas"), withIntermediateDirectories: false)
            let files = [
                ("SPEC.md", ScopeTemplates.spec(slug: slug, date: String(stamp.prefix(10)))),
                ("AGENTS.md", ScopeTemplates.agents),
                ("CONTRIBUTING.md", ScopeTemplates.contributing),
                ("deltas/TEMPLATE.md", ScopeTemplates.delta),
                ("deltas/\(stamp)-create-scope.md", ScopeTemplates.creation(slug: slug, context: context)),
            ]
            for (name, text) in files {
                try Data(text.utf8).write(to: staging.appending(path: name), options: .withoutOverwriting)
            }
            _ = try git(["init", "-q"], staging)
            _ = try git(["add", "-A"], staging)
            _ = try git(["commit", "-q", "-m", "docs: create the \(slug) scope"], staging)
            if let remote { _ = try git(["remote", "add", "origin", remote], staging) }
            try manager.moveItem(at: staging, to: target)
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
        do {
            try ScopeRegistry.assign(target, to: context, machine)
        } catch {
            throw ScopeError("Created \(target.path), but could not assign it to \(context): \(error). "
                             + "Retry with `halcyon scope assign`")
        }
        return target
    }
}

/// The files a new scope starts with. The owner edits the scope's copies; Halcyon never rewrites them.
package enum ScopeTemplates {
    /// UTC `YYYY-MM-DDTHH-MM-SSZ`, the delta file prefix.
    package static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { value.map { $0 < 10 ? "0\($0)" : "\($0)" } ?? "00" }
        return "\(c.year ?? 1970)-\(two(c.month))-\(two(c.day))T\(two(c.hour))-\(two(c.minute))-\(two(c.second))Z"
    }

    package static func spec(slug: String, date: String) -> String {
        """
        # \(slug)

        **Revision 0.1.0 · \(date)**

        ## Purpose

        What this scope covers and why it exists.

        ## Current behaviour

        What is true now. Change it only together with a delta in `deltas/`.

        ## Constraints

        Rules every change must keep.

        """
    }

    package static let agents = """
        # Agent instructions

        This folder is a scope: the record of what changed here, why and when.

        - Read `SPEC.md`, `CONTRIBUTING.md` and the most recent files in `deltas/` before changing anything.
        - Record your work here as deltas, from `deltas/TEMPLATE.md`. Name each file `YYYY-MM-DDTHH-MM-SSZ-slug.md`, in UTC.
        - Keep `SPEC.md` current. A change to `SPEC.md` lands in the same commit as its delta.
        - Work only in this scope. Don't touch another scope unless the owner explicitly asks.
        - Commit on a branch. Push or merge only where `CONTRIBUTING.md` allows.
        - Write an owner decision only from the owner's own words, with the date.
        - Keep proposals, evidence and decisions apart. A passing check is evidence, not acceptance.
        - A delta is `proposed` while you draft it with the owner, `in progress` while you implement it, and `applied` once it has taken effect.

        """

    package static let contributing = """
        # Contributing

        ## Checks

        The commands that must pass before a commit. None yet.

        ## Commits

        Conventional Commits, one coherent change each. A commit that changes `SPEC.md` includes its delta.

        ## Push and merge

        Policy: none. Agents never push or merge. The owner changes this section to allow it.

        """

    package static let delta = """
        # Title

        - **Status:** proposed | accepted | in progress | applied | rejected | superseded by `deltas/<file>`
        - **Owner decision:** the owner's words and the date, or "pending"
        - **Authority:** who made or requested the change, under which policy or delegation
        - **Base revision:** the commit the change starts from
        - **What:** the SPEC sections or behaviour that change, before and after
        - **Why:** the request or reason
        - **Effects:** consumers, compatibility and migration
        - **Evidence:** checks run and their results, and Halcyon job or attempt references, kept apart from the decision
        - **Rollback:** how to undo it

        """

    package static func creation(slug: String, context: String) -> String {
        """
        # Create the \(slug) scope

        - **Status:** applied
        - **Owner decision:** pending
        - **Authority:** the owner, through `halcyon scope new` or `hal`
        - **Base revision:** none, this is the first commit
        - **What:** adds `SPEC.md`, `AGENTS.md`, `CONTRIBUTING.md` and `deltas/` from Halcyon's templates
        - **Why:** start a record of what changes in this scope, why and when
        - **Effects:** none outside this folder. This machine records the scope under Context `\(context)`
        - **Evidence:** none
        - **Rollback:** run `halcyon scope unassign` on this folder, then delete it

        """
    }
}

import Foundation

/// One delta as `hal` lists it: what its file says, never what someone might conclude from it.
package struct Delta: Equatable, Sendable {
    /// Its path from the scope's folder.
    package let file: String
    package let title: String
    /// Its status, one of the template's. Nil when the file has none or uses other words.
    package let status: String?
    /// The words a file uses instead of a template status.
    package let said: String?

    package init(file: String, title: String, status: String?, said: String? = nil) {
        (self.file, self.title, self.status, self.said) = (file, title, status, said)
    }

    /// The first status line: `- **Status:** applied`, `Status: Approved by…`, `| Status | Proposed |`.
    static func status(in text: String) -> (status: String?, said: String?) {
        for line in text.split(separator: "\n") {
            guard let mark = line.range(of: #"\bstatus\b\**\s*[:|—]"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            let words = line[mark.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " *|"))
            if let status = ScopeCheck.status(words) { return (status, nil) }
            return (nil, words.isEmpty ? nil : words)
        }
        return (nil, nil)
    }
}

extension ScopeDiscovery {
    /// A scope's deltas by status, open work first, then newest first. Numbered names are older than dated ones.
    package static func inventory(_ dir: URL) -> [Delta] {
        let kind = layout(dir), folder = kind == .docs ? "docs/deltas" : "deltas"
        let found = deltas(dir, kind).map { name in
            let file = folder + "/" + name
            // The title and status are at the top.
            let handle = try? FileHandle(forReadingFrom: dir.appending(path: file))
            defer { try? handle?.close() }
            let text = String(decoding: (try? handle?.read(upToCount: 8192)) ?? Data(), as: UTF8.self)
            let title = text.split(separator: "\n").first { $0.hasPrefix("# ") }?.dropFirst(2).replacingOccurrences(of: "`", with: "")
            let (status, said) = Delta.status(in: text)
            return Delta(file: file, title: title ?? String(name.dropLast(3)), status: status, said: said)
        }
        func dated(_ delta: Delta) -> Bool { delta.file.dropFirst(folder.count + 1).first?.isNumber == true }
        let newest = found.filter(dated).reversed() + found.filter { !dated($0) }.reversed()
        let order = ["in progress", "proposed", "accepted", "applied", "superseded", "rejected"]
        return order.flatMap { status in newest.filter { $0.status == status } }
            + newest.filter { $0.status == nil && $0.said != nil } + newest.filter { $0.status == nil && $0.said == nil }
    }
}

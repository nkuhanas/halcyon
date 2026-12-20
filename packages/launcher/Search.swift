import Foundation

package enum LauncherScope: String, Sendable { case apps, clipboard, terminal, actions, windows, scopes }

package struct LauncherQuery: Equatable, Sendable {
    package let scope: LauncherScope
    package let text: String

    package init(_ scope: LauncherScope, _ text: String) {
        self.scope = scope
        self.text = text
    }

    /// `Cmd+Tab` searches windows only and ignores prefixes.
    package static func parse(_ raw: String, windowsOnly: Bool) -> Self {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if windowsOnly { return Self(.windows, trimmed) }
        let prefixes: [Character: LauncherScope] = [">": .clipboard, "!": .terminal, ":": .actions, "@": .scopes]
        guard let first = trimmed.first, let scope = prefixes[first] else { return Self(.apps, trimmed) }
        return Self(scope, String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Tiers never overlap: exact, prefix, word start or initials, contiguous, scattered.
/// Within a tier, shorter candidates and earlier, tighter matches score higher.
package enum Matcher {
    private static func fold(_ text: String) -> [Character] {
        // Fold per character so positions still line up with word starts in the original.
        text.map { String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).first ?? $0 }
    }

    private static func wordStarts(_ text: String) -> [Bool] {
        let chars = Array(text)
        return chars.indices.map { i in
            guard i > 0 else { return true }
            let previous = chars[i - 1], current = chars[i]
            return !(previous.isLetter || previous.isNumber) && (current.isLetter || current.isNumber)
                || previous.isLowercase && current.isUppercase
        }
    }

    private static func tier(_ base: Int, _ penalty: Int) -> Int { base - min(max(penalty, 0), 1999) }

    package static func score(_ query: String, _ candidate: String) -> Int? {
        let q = fold(query), c = fold(candidate)
        if q.isEmpty { return 0 }
        guard q.count <= c.count else { return nil }
        let extra = c.count - q.count
        if q == c { return 10_000 }
        if c.starts(with: q) { return tier(8_000, extra) }
        let starts = wordStarts(candidate)
        // Initials: every query character lands on a word start, in order.
        var next = 0
        for (i, char) in c.enumerated() where next < q.count && starts[i] && char == q[next] { next += 1 }
        if next == q.count { return tier(6_000, extra) }
        var substring: Int?
        for i in 0...extra where Array(c[i..<(i + q.count)]) == q {
            if starts[i] { return tier(6_000, extra + i) }
            substring = substring ?? i
        }
        if let i = substring { return tier(4_000, extra + i) }
        // Scattered: leftmost subsequence, penalized by gaps and a late start.
        var position = 0, gaps = 0, first: Int?
        for char in q {
            guard let found = c[position...].firstIndex(of: char) else { return nil }
            if first == nil { first = found } else { gaps += found - position }
            position = found + 1
        }
        return tier(2_000, gaps * 4 + (first ?? 0) + extra)
    }

    package static func rank<T>(_ items: [T], query: String, key: (T) -> String, boost: (T) -> Double) -> [T] {
        items.enumerated()
            .compactMap { index, item in score(query, key(item)).map { (index, item, Double($0) + boost(item)) } }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
            .map(\.1)
    }
}

/// What Enter on an app does, given how many of its windows are open.
package enum Arrival: Equatable, Sendable {
    case launch, go, choose

    package init(windows: Int, anyway: Bool) {
        self = anyway || windows == 0 ? .launch : windows == 1 ? .go : .choose
    }
}

/// The workspaces an app is open on, as the row shows them: "3 · 7".
package func workspaceLabel(_ slots: [Int]) -> String {
    Set(slots).sorted().map(String.init).joined(separator: " · ")
}

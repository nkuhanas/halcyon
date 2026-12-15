// Iterative arena. Leaf n is the second workspace's resident.
struct Frame {
    var x = 0, y = 0, w = 3840, h = 2160
    func parts(_ horizontal: Bool) -> (Self, Self) {
        var a = self
        var b = self
        if horizontal {
            a.w = w / 2
            b.x += a.w
            b.w -= a.w
        } else {
            a.h = h / 2
            b.y += a.h
            b.h -= a.h
        }
        return (a, b)
    }
    var token: UInt64 { UInt64(x) << 48 | UInt64(y) << 32 | UInt64(w) << 16 | UInt64(h) }
}

struct Node {
    var p = -1, l = -1, r = -1
    var horizontal = false
    var f = Frame()
}

struct Tree {
    let n: Int
    let deep: Bool
    var nodes: [Node]
    var stack: [Int] = []
    var hidden: [Int] = []
    var root = 0

    init(_ n: Int, _ deep: Bool) {
        self.n = n
        self.deep = deep
        nodes = Array(repeating: Node(), count: 2 * n)
        stack.reserveCapacity(n + 1)
        hidden.reserveCapacity(n)
        var width = 1
        for i in 1..<n {
            if i == 2 * width { width *= 2 }
            root = insert(i, deep ? i - 1 : i - width, i, root)
        }
    }

    mutating func replace(_ old: Int, _ next: Int, _ p: Int, _ owner: Int) -> Int {
        nodes[next].p = p
        if p < 0 { return next }
        if nodes[p].l == old {
            nodes[p].l = next
        } else {
            precondition(nodes[p].r == old)
            nodes[p].r = next
        }
        return owner
    }

    mutating func insert(_ id: Int, _ at: Int, _ step: Int, _ owner: Int) -> Int {
        let branch = n + id
        let f = nodes[at].f
        let px = f.x + (step * 17 % max(f.w, 1))
        let py = f.y + (step * 29 % max(f.h, 1))
        let horizontal = f.w >= f.h
        let first = horizontal ? 2 * (px - f.x) < f.w : 2 * (py - f.y) < f.h
        let l = first ? id : at
        let r = first ? at : id
        let p = nodes[at].p
        nodes[branch] = Node(p: p, l: l, r: r, horizontal: horizontal, f: f)
        let result = replace(at, branch, p, owner)
        let (a, b) = f.parts(horizontal)
        nodes[l].p = branch
        nodes[l].f = a
        nodes[r].p = branch
        nodes[r].f = b
        return result
    }

    mutating func remove(_ id: Int, _ owner: Int) -> Int {
        let index = nodes[id].p
        let parent = nodes[index]
        let sibling = parent.l == id ? parent.r : parent.l
        nodes[sibling].f = parent.f
        nodes[id].p = -1
        return replace(index, sibling, parent.p, owner)
    }

    mutating func resolve(_ step: Int) -> UInt64 {
        nodes[root].f = Frame(w: step & 1 == 0 ? 3840 : 1512, h: step & 1 == 0 ? 2160 : 982)
        stack.append(root)
        var h: UInt64 = 0
        while let index = stack.popLast() {
            let item = nodes[index]
            if item.l < 0 {
                h = mix(h, item.f.token ^ UInt64(index))
                continue
            }
            let (a, b) = item.f.parts(item.horizontal)
            nodes[item.l].f = a
            nodes[item.r].f = b
            stack.append(item.r)
            stack.append(item.l)
        }
        return h
    }

    func focus(_ step: Int) -> UInt64 {
        let f = nodes[(step * 37) % n].f
        var best = Int.max
        var winner = n
        for i in 0..<n {
            let other = nodes[i].f
            let dx = 2 * (other.x - f.x) + other.w - f.w
            let dy = 2 * (other.y - f.y) + other.h - f.h
            if dx <= 0 { continue }
            let score = dx * dx + 4 * dy * dy
            if score < best {
                best = score
                winner = i
            }
        }
        return UInt64(winner)
    }

    mutating func move(_ step: Int) -> UInt64 {
        let id = n - 1
        root = remove(id, root)
        let second = insert(id, n, step, n)
        let away = nodes[id].f.token
        precondition(remove(id, second) == n)
        root = insert(id, deep ? n - 2 : (step * 37) % (n - 1), step, root)
        return mix(away, resolve(step))
    }

    mutating func solo(_ step: Int) -> UInt64 {
        // A presentation mask preserves the base tree. Restore against unchanged leaf links.
        let id = (step * 37) % n
        for i in 0..<n where i != id { hidden.append(i) }
        let old = nodes[id].f
        nodes[id].f = nodes[root].f
        var h = nodes[id].f.token
        for i in hidden {
            let p = nodes[i].p
            precondition(nodes[p].l == i || nodes[p].r == i)
            h = mix(h, UInt64(i))
        }
        nodes[id].f = old
        hidden.removeAll(keepingCapacity: true)
        return h
    }

    func invariant() -> UInt64 {
        var visited = Set<Int>()
        var work = [root]
        var h: UInt64 = 0
        while let i = work.popLast() {
            precondition(visited.insert(i).inserted)
            let item = nodes[i]
            h = mix(h, item.f.token ^ UInt64(i))
            if item.l >= 0 {
                let (a, b) = item.f.parts(item.horizontal)
                precondition(nodes[item.l].p == i && nodes[item.r].p == i)
                precondition(nodes[item.l].f.token == a.token && nodes[item.r].f.token == b.token)
                work.append(item.r)
                work.append(item.l)
            }
        }
        precondition(visited.count == 2 * n - 1 && nodes[n].p == -1 && hidden.isEmpty)
        return h
    }
}

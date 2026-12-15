"""Independent reference for the short non-timing run. Python 3.11+."""

from collections import deque

TIERS = [(30, 20, 2, 6), (150, 60, 4, 24), (1000, 200, 16, 100)]
MASK = (1 << 64) - 1


def mix(a, b):
    return (a ^ b) * 1099511628211 & MASK


def token(box):
    return sum(number << shift for number, shift in zip(box, (48, 32, 16, 0)))


def halves(box, horizontal):
    # Cut at the floor of the midpoint. Remainder belongs to the second half.
    x, y, w, h = box
    if horizontal:
        return (x, y, w // 2, h), (x + w // 2, y, w - w // 2, h)
    return (x, y, w, h // 2), (x, y + h // 2, w, h - h // 2)


def split(box, tick):
    x, y, w, h = box
    axis = w >= h
    cursor = tick * (17 if axis else 29) % max(w, h, 1)
    return axis, cursor * 2 < max(w, h)


class ReferenceTree:
    def __init__(self, size, skew):
        self.base = (0, 0, 3840, 2160)
        self.n = size
        self.skew = skew
        self.root = 0
        self.branch = {}
        self.parents = {}
        self.box = {0: self.base}
        pending = deque()
        for i in range(1, size):
            if not skew and not pending:
                pending.extend(range(i))  # New depth visits prior leaves in ID order.
            at = i - 1 if skew else pending.popleft()
            self.add(i, at, i)

    def substitute(self, old, new):
        if self.root == old:
            self.root = new
            return
        parent = self.parents[old]
        left, right, axis = self.branch[parent]
        self.branch[parent] = (new if old == left else left, new if old == right else right, axis)
        self.parents[new] = parent

    def add(self, i, at, tick):
        box = self.box[at]
        axis, first = split(box, tick)
        branch = i + self.n
        self.substitute(at, branch)
        a, b = (i, at) if first else (at, i)
        self.branch[branch] = a, b, axis
        self.parents[a] = self.parents[b] = branch
        self.box[branch] = box
        self.box[a], self.box[b] = halves(box, axis)

    def walk(self, tick, all_nodes=False):
        self.box[self.root] = self.base if tick % 2 == 0 else (0, 0, 1512, 982)
        work = [self.root]
        h = 0
        while work:
            i = work.pop()
            if i in self.branch:
                a, b, axis = self.branch[i]
                self.box[a], self.box[b] = halves(self.box[i], axis)
                work.extend([b, a])
            if all_nodes or i not in self.branch:
                h = mix(h, token(self.box[i]) ^ i)
        return h

    def move(self, tick):
        i = self.n - 1
        old = self.parents[i]
        a, b, _ = self.branch.pop(old)
        other = b if a == i else a
        self.substitute(old, other)
        self.box[other] = self.box[old]
        axis, first = split(self.base, tick)
        away = halves(self.base, axis)[0 if first else 1]
        self.add(i, i - 1 if self.skew else tick * 37 % i, tick)
        return mix(token(away), self.walk(tick))


def expected(tier):
    n, w, d, c = TIERS[tier]
    ids = range(n)

    def lookup(i):
        return i + 900 + i // 3 + 70 + (i % w) % d + len(range(i % w, n, w))

    for case in (
        "create",
        "lookup",
        "reduce",
        "retire",
        "snapshot",
        "held",
        "publish",
        "allClients",
        "admit",
        "tree",
        "direction",
        "topology",
        "move",
        "deepMove",
        "solo",
        "turn",
        "abi",
        "copyFrame",
    ):
        windows = [[1, i % w, i // 3, 0, i] for i in ids]
        tree = ReferenceTree(n, case == "deepMove")
        h = rev = 0
        for tick in range(13):
            i = tick * 37 % n
            record = windows[i]
            previous = record[4]
            if case in ("reduce", "held", "publish", "allClients", "turn") and tick % 11:
                if tick % 7 == 0:
                    record[1] = (record[1] + 1) % w
                record[3] = tick + 1
                record[4] = record[3] * 17
                rev += 1
            if case in ("create", "lookup"):
                value = lookup(i)
            elif case == "reduce":
                value = record[4]
            elif case == "retire":
                record[:] = [record[0] + 1, (record[1] + 1) % w, i // 3, 0, 0]
                value = (record[0] << 32) + sum(r[1] == record[1] for r in windows)
            elif case == "snapshot":
                value = n << 32 | n - 1
            elif case == "held":
                value = previous << 32 | record[4]
            elif case == "allClients":
                value = 0
                for client in range(c):
                    for row in windows:
                        if row[1] % d == client % d:
                            value = mix(value, row[4] ^ client)
            elif case in ("admit", "turn", "publish"):
                outcome = (
                    2
                    if tick % 5 == 0
                    else 3
                    if tick % 13 == 0
                    else 4
                    if record[1] % d == (tick % c) % d
                    else 5
                )
                value = (
                    outcome
                    if case == "admit"
                    else i
                    if case == "publish"
                    else mix(tree.move(tick), outcome)
                )
                if case != "admit":
                    for client in range(record[1] % d, c, d):
                        value = mix(
                            mix(value, (i + 100) << 32 | record[0]),
                            record[1] << 32 | (record[4] ^ client),
                        )
            elif case == "tree":
                value = token(tree.box[n - 1])
            elif case == "direction":

                def center(k):
                    x, y, width, height = tree.box[k]
                    return x + width / 2, y + height / 2

                x, y = center(i)
                choices = []
                for k in ids:
                    a, b = center(k)
                    if a > x:
                        choices.append(((a - x) ** 2 + 4 * (b - y) ** 2, k))
                value = min(choices, default=(None, n))[1]
            elif case in ("move", "deepMove"):
                value = tree.move(tick)
            elif case in ("topology", "copyFrame"):
                value = tree.walk(tick)
                if case == "copyFrame":
                    for k in ids:
                        x, y, width, height = tree.box[k]
                        value = mix(mix(value, x << 32 | y), width << 32 | height)
            elif case == "solo":
                value = token(tree.base)
                for k in ids:
                    if k != i:
                        value = mix(value, k)
            else:
                assert case == "abi"
                value = tick
            h = mix(h, value)
        graph = 0
        for r in windows:
            for field in r:
                graph = mix(graph, field)
        yield case, f"{h:016x}", str(mix(graph, rev)), str(tree.walk(12, True))


def check(tier, observations, full):
    actual = {r["case"]: r["digest"] for r in observations if "case" in r}
    posts = {r["check"]: (r["graph"], r["tree"]) for r in observations if "check" in r}
    for index, (name, digest, graph, tree) in enumerate(expected(tier)):
        if full or name in actual:
            if actual.get(name) != digest:
                raise ValueError((tier, name, actual.get(name), digest))
            if full and posts[index] != (graph, tree):
                raise ValueError((tier, name, posts[index], graph, tree))
    if "turn" not in actual:
        raise ValueError("Missing turn")

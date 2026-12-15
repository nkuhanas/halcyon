use crate::mix;
const NIL: usize = usize::MAX;
#[derive(Copy, Clone)]
struct Frame {
    x: usize,
    y: usize,
    w: usize,
    h: usize,
}
impl Frame {
    fn parts(self, horizontal: bool) -> (Self, Self) {
        let (mut a, mut b) = (self, self);
        if horizontal {
            a.w = self.w / 2;
            b.x += a.w;
            b.w -= a.w;
        } else {
            a.h = self.h / 2;
            b.y += a.h;
            b.h -= a.h;
        }
        (a, b)
    }
    fn token(self) -> u64 {
        ((self.x << 48) | (self.y << 32) | (self.w << 16) | self.h) as u64
    }
}
#[derive(Copy, Clone)]
struct Node {
    p: usize,
    l: usize,
    r: usize,
    horizontal: bool,
    f: Frame,
}
pub struct Tree {
    n: usize,
    deep: bool,
    nodes: Vec<Node>,
    stack: Vec<usize>,
    hidden: Vec<usize>,
    root: usize,
}

impl Tree {
    pub fn new(n: usize, deep: bool) -> Self {
        let empty = Node {
            p: NIL,
            l: NIL,
            r: NIL,
            horizontal: false,
            f: Frame {
                x: 0,
                y: 0,
                w: 3840,
                h: 2160,
            },
        };
        let mut t = Self {
            n,
            deep,
            nodes: vec![empty; 2 * n],
            stack: Vec::with_capacity(n + 1),
            hidden: Vec::with_capacity(n),
            root: 0,
        };
        let mut width = 1;
        for i in 1..n {
            if i == 2 * width {
                width *= 2;
            }
            t.root = t.insert(i, if deep { i - 1 } else { i - width }, i, t.root);
        }
        t
    }

    fn replace(&mut self, old: usize, next: usize, p: usize, owner: usize) -> usize {
        self.nodes[next].p = p;
        if p == NIL {
            return next;
        }
        if self.nodes[p].l == old {
            self.nodes[p].l = next
        } else {
            assert_eq!(self.nodes[p].r, old);
            self.nodes[p].r = next
        }
        owner
    }
    fn insert(&mut self, id: usize, at: usize, step: usize, owner: usize) -> usize {
        let branch = self.n + id;
        let f = self.nodes[at].f;
        let px = f.x + step * 17 % f.w.max(1);
        let py = f.y + step * 29 % f.h.max(1);
        let horizontal = f.w >= f.h;
        let first = if horizontal {
            2 * (px - f.x) < f.w
        } else {
            2 * (py - f.y) < f.h
        };
        let (l, r) = if first { (id, at) } else { (at, id) };
        let p = self.nodes[at].p;
        self.nodes[branch] = Node {
            p,
            l,
            r,
            horizontal,
            f,
        };
        let result = self.replace(at, branch, p, owner);
        let (a, b) = f.parts(horizontal);
        self.nodes[l].p = branch;
        self.nodes[l].f = a;
        self.nodes[r].p = branch;
        self.nodes[r].f = b;
        result
    }
    fn remove(&mut self, id: usize, owner: usize) -> usize {
        let parent = self.nodes[self.nodes[id].p];
        let sibling = if parent.l == id { parent.r } else { parent.l };
        self.nodes[sibling].f = parent.f;
        let index = self.nodes[id].p;
        self.nodes[id].p = NIL;
        self.replace(index, sibling, parent.p, owner)
    }
    pub fn resolve(&mut self, step: usize) -> u64 {
        self.nodes[self.root].f = if step & 1 == 0 {
            Frame {
                x: 0,
                y: 0,
                w: 3840,
                h: 2160,
            }
        } else {
            Frame {
                x: 0,
                y: 0,
                w: 1512,
                h: 982,
            }
        };
        self.stack.push(self.root);
        let mut h = 0;
        while let Some(index) = self.stack.pop() {
            let item = self.nodes[index];
            if item.l == NIL {
                h = mix(h, item.f.token() ^ index as u64);
                continue;
            }
            let (a, b) = item.f.parts(item.horizontal);
            self.nodes[item.l].f = a;
            self.nodes[item.r].f = b;
            self.stack.push(item.r);
            self.stack.push(item.l);
        }
        h
    }
    pub fn focus(&self, step: usize) -> u64 {
        let f = self.nodes[(step * 37) % self.n].f;
        let (mut best, mut winner) = (isize::MAX, self.n);
        for i in 0..self.n {
            let o = self.nodes[i].f;
            let dx = (2 * o.x + o.w) as isize - (2 * f.x + f.w) as isize;
            let dy = (2 * o.y + o.h) as isize - (2 * f.y + f.h) as isize;
            if dx <= 0 {
                continue;
            }
            let score = dx * dx + 4 * dy * dy;
            if score < best {
                best = score;
                winner = i;
            }
        }
        winner as u64
    }
    pub fn step(&mut self, step: usize) -> u64 {
        let id = self.n - 1;
        self.root = self.remove(id, self.root);
        let second = self.insert(id, self.n, step, self.n);
        let away = self.nodes[id].f.token();
        assert_eq!(self.remove(id, second), self.n);
        self.root = self.insert(
            id,
            if self.deep {
                self.n - 2
            } else {
                step * 37 % (self.n - 1)
            },
            step,
            self.root,
        );
        mix(away, self.resolve(step))
    }
    pub fn solo(&mut self, step: usize) -> u64 {
        let id = step * 37 % self.n;
        for i in 0..self.n {
            if i != id {
                self.hidden.push(i);
            }
        }
        let old = self.nodes[id].f;
        self.nodes[id].f = self.nodes[self.root].f;
        let mut h = self.nodes[id].f.token();
        for &i in &self.hidden {
            let p = self.nodes[i].p;
            assert!(self.nodes[p].l == i || self.nodes[p].r == i);
            h = mix(h, i as u64);
        }
        self.nodes[id].f = old;
        self.hidden.clear();
        h
    }
    pub fn invariant(&self) -> u64 {
        let mut visited = std::collections::HashSet::new();
        let mut work = vec![self.root];
        let mut h = 0;
        while let Some(i) = work.pop() {
            assert!(visited.insert(i));
            let item = self.nodes[i];
            h = mix(h, item.f.token() ^ i as u64);
            if item.l != NIL {
                let (a, b) = item.f.parts(item.horizontal);
                assert_eq!(self.nodes[item.l].p, i);
                assert_eq!(self.nodes[item.r].p, i);
                assert_eq!(self.nodes[item.l].f.token(), a.token());
                assert_eq!(self.nodes[item.r].f.token(), b.token());
                work.push(item.r);
                work.push(item.l);
            }
        }
        assert_eq!(visited.len(), 2 * self.n - 1);
        assert_eq!(self.nodes[self.n].p, NIL);
        assert!(self.hidden.is_empty());
        h
    }
}

impl Tree {
    pub fn last(&self) -> u64 {
        self.nodes[self.n - 1].f.token()
    }
    pub fn materialize(&self, out: &mut [crate::Change]) {
        for (i, c) in out[..self.n].iter_mut().enumerate() {
            let f = self.nodes[i].f;
            *c = crate::Change {
                id: f.x as u32,
                generation: f.y as u32,
                workspace: f.w as u32,
                value: f.h as u32,
            };
        }
    }
}

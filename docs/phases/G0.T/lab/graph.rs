use crate::{Change, consume, mix};
use std::collections::HashMap;

#[derive(Copy, Clone)]
pub struct Scale {
    pub windows: usize,
    pub spaces: usize,
    pub displays: usize,
    pub agents: usize,
}
pub const TIERS: [Scale; 3] = [
    Scale {
        windows: 30,
        spaces: 20,
        displays: 2,
        agents: 6,
    },
    Scale {
        windows: 150,
        spaces: 60,
        displays: 4,
        agents: 24,
    },
    Scale {
        windows: 1000,
        spaces: 200,
        displays: 16,
        agents: 100,
    },
];

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Row {
    generation: u32,
    space: u32,
    app: u32,
    sequence: u32,
    pub value: u32,
}
pub struct Graph {
    scale: Scale,
    pub rows: Vec<Row>,
    by_id: HashMap<u32, usize>,
    processes: Vec<u32>,
    counts: Vec<u32>,
    routes: Vec<u32>,
    displays: Vec<u32>,
    clients: Vec<u32>,
    intent: u32,
    revision: u32,
}

impl Graph {
    pub fn new(s: Scale) -> Self {
        let mut g = Self {
            scale: s,
            rows: Vec::with_capacity(s.windows),
            by_id: HashMap::with_capacity(s.windows),
            processes: vec![],
            counts: vec![],
            routes: vec![],
            displays: vec![],
            clients: vec![],
            intent: 0,
            revision: 0,
        };
        for i in 0..s.windows.div_ceil(3) {
            g.processes.push((i + 900) as u32);
        }
        for i in 0..s.displays {
            g.displays.push((i + 70) as u32);
        }
        for i in 0..s.spaces {
            g.routes.push((i % s.displays) as u32);
            g.counts.push(0);
        }
        for i in 0..s.agents {
            g.clients.push((i % s.displays) as u32);
        }
        for i in 0..s.windows {
            let space = i % s.spaces;
            g.rows.push(Row {
                generation: 1,
                space: space as u32,
                app: (i / 3) as u32,
                sequence: 0,
                value: i as u32,
            });
            g.counts[space] += 1;
            g.by_id.insert((i + 100) as u32, i);
        }
        g
    }

    #[inline(never)]
    pub fn lookup(&self, step: usize) -> u64 {
        let id = (step * 37 % self.scale.windows + 100) as u32;
        let Some(&i) = self.by_id.get(&id) else {
            return 0;
        };
        let r = self.rows[i];
        (r.value
            + self.processes[r.app as usize]
            + self.displays[self.routes[r.space as usize] as usize]
            + self.counts[r.space as usize]) as u64
    }

    pub fn reduce(&mut self, step: usize) -> usize {
        let i = step * 37 % self.scale.windows;
        let seq = (step + 1) as u32;
        let old = self.rows[i];
        if (if step % 11 == 0 { old.sequence } else { seq }) > old.sequence {
            if step % 7 == 0 {
                let next = (old.space as usize + 1) % self.scale.spaces;
                self.counts[old.space as usize] -= 1;
                self.rows[i].space = next as u32;
                self.counts[next] += 1;
            }
            self.rows[i].sequence = seq;
            self.rows[i].value = seq.wrapping_mul(17);
            self.revision += 1;
        }
        i
    }

    pub fn retire(&mut self, step: usize) -> u64 {
        let i = step * 37 % self.scale.windows;
        let id = (i + 100) as u32;
        let old = self.rows[i];
        assert_eq!(self.by_id.remove(&id), Some(i));
        self.counts[old.space as usize] -= 1;
        let next = (old.space as usize + 1) % self.scale.spaces;
        self.rows[i] = Row {
            generation: old.generation + 1,
            space: next as u32,
            app: old.app,
            sequence: 0,
            value: 0,
        };
        self.by_id.insert(id, i);
        self.counts[next] += 1;
        assert_ne!(self.rows[self.by_id[&id]].generation, old.generation);
        (self.rows[i].generation as u64) << 32 | self.counts[next] as u64
    }

    pub fn admit(&mut self, step: usize) -> u64 {
        let id = (step * 37 % self.scale.windows + 100) as u32;
        let token = self.intent;
        if step % 5 == 0 {
            self.intent += 1;
        }
        let Some(&i) = self.by_id.get(&id) else {
            return 1;
        };
        if self.rows[i].generation != 1 {
            return 1;
        }
        if token != self.intent {
            return 2;
        }
        if step % 13 == 0 {
            return 3;
        }
        let space = self.rows[i].space as usize;
        if self.routes[space] == self.clients[step % self.clients.len()] {
            4
        } else {
            5
        }
    }

    pub fn publish(&self, i: usize, out: &mut [Change]) -> usize {
        let r = self.rows[i];
        let d = self.routes[r.space as usize];
        let mut n = 0;
        for (c, &client) in self.clients.iter().enumerate() {
            if client == d {
                out[n] = Change {
                    id: (i + 100) as u32,
                    generation: r.generation,
                    workspace: r.space,
                    value: r.value ^ c as u32,
                };
                n += 1;
            }
        }
        n
    }

    #[inline(never)]
    pub fn full_projection(&self) -> u64 {
        let mut h = 0;
        for c in 0..self.clients.len() {
            for r in &self.rows {
                if self.routes[r.space as usize] == self.clients[c] {
                    h = mix(h, (r.value ^ c as u32) as u64);
                }
            }
        }
        h
    }

    #[inline(never)]
    pub fn snapshot(&self) -> u64 {
        let mut list = Vec::with_capacity(self.rows.len());
        for (i, r) in self.rows.iter().enumerate() {
            list.push(Change {
                id: (i + 100) as u32,
                generation: r.generation,
                workspace: r.space,
                value: r.value,
            });
        }
        unsafe { consume(list.as_ptr().cast(), list.len() * size_of::<Change>()) };
        (list.len() as u64) << 32 | list.last().unwrap().value as u64
    }

    #[inline(never)]
    pub fn retained(&mut self, step: usize) -> u64 {
        // Preserve an old slice through the write. Unchanged observations can reuse the storage.
        let prior = if step % 11 != 0 {
            Some(self.rows.clone())
        } else {
            None
        };
        let i = self.reduce(step);
        let old = prior.as_ref().unwrap_or(&self.rows);
        unsafe { consume(old.as_ptr().cast(), old.len() * size_of::<Row>()) };
        (old[i].value as u64) << 32 | self.rows[i].value as u64
    }

    pub fn invariant(&self) -> u64 {
        let mut observed = vec![0u32; self.counts.len()];
        let mut h = 0;
        for (i, r) in self.rows.iter().enumerate() {
            assert_eq!(self.by_id[&((i + 100) as u32)], i);
            observed[r.space as usize] += 1;
            for v in [r.generation, r.space, r.app, r.sequence, r.value] {
                h = mix(h, v as u64);
            }
        }
        assert_eq!(observed, self.counts);
        mix(h, self.revision as u64)
    }
}

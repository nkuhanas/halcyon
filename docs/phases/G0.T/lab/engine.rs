pub mod events;
mod graph;
mod tree;
use graph::{Graph, TIERS};
use std::ffi::{c_char, c_void};
use tree::Tree;

#[repr(C)]
#[derive(Default, Clone, Copy)]
pub struct Change {
    id: u32,
    generation: u32,
    workspace: u32,
    value: u32,
}
#[repr(C)]
pub struct ResultRow {
    digest: u64,
    written: u64,
}
const BAD: ResultRow = ResultRow {
    digest: 0,
    written: u64::MAX,
};
#[repr(C)]
struct Plan {
    rounds: i32,
    batch: i32,
    warm: i32,
    name: *const c_char,
}

unsafe extern "C" {
    fn now_ns() -> u64;
    fn bench_begin(name: *const c_char, capacity: usize);
    fn bench_aux(name: *const c_char, values: *mut u64, count: usize);
    fn consume(ptr: *const c_void, len: usize);
    fn plan(id: i32, tier: i32) -> Plan;
    fn bench_plan(id: i32, tier: i32);
    fn bench_sample(ns: u64);
    fn bench_end(digest: u64, ops: u64, high: i32, drops: i32, rejects: i32);
}

#[inline(always)]
fn mix(x: u64, value: u64) -> u64 {
    (x ^ value).wrapping_mul(1099511628211)
}

pub struct Engine {
    g: Graph,
    t: Tree,
    tier: usize,
}
impl Engine {
    fn new(tier: usize, deep: bool) -> Self {
        let s = TIERS[tier];
        Self {
            g: Graph::new(s),
            t: Tree::new(s.windows, deep),
            tier,
        }
    }

    #[inline(never)]
    fn apply(&mut self, action: usize, step: usize, out: &mut [Change]) -> (u64, usize) {
        let s = TIERS[self.tier];
        let g = &mut self.g;
        let t = &mut self.t;
        let h = match action {
            0 => Graph::new(s).lookup(step),
            1 => g.lookup(step),
            2 => {
                let i = g.reduce(step);
                g.rows[i].value as u64
            }
            3 => g.retire(step),
            4 => g.snapshot(),
            5 => g.retained(step),
            6 => {
                let i = g.reduce(step);
                return (i as u64, g.publish(i, out));
            }
            7 => {
                g.reduce(step);
                g.full_projection()
            }
            8 => g.admit(step),
            9 => Tree::new(s.windows, false).last(),
            10 => t.focus(step),
            11 => t.resolve(step),
            12 | 13 => t.step(step),
            14 => t.solo(step),
            15 => {
                let i = g.reduce(step);
                let admission = g.admit(step);
                return (mix(t.step(step), admission), g.publish(i, out));
            }
            16 => step as u64,
            17 => {
                let h = t.resolve(step);
                t.materialize(out);
                return (h, s.windows);
            }
            _ => unreachable!(),
        };
        (h, 0)
    }
}

// One caller at a time. A selected-kernel instance never constructs the Rust resource graph.
pub enum Handle {
    Whole(Engine),
    Layout(Tree),
}

#[unsafe(no_mangle)]
pub extern "C" fn lab_v1_create(tier: i32, mode: i32) -> *mut Handle {
    if !(0..3).contains(&tier) || !(0..3).contains(&mode) {
        return std::ptr::null_mut();
    }
    let i = tier as usize;
    Box::into_raw(Box::new(if mode == 2 {
        Handle::Layout(Tree::new(TIERS[i].windows, false))
    } else {
        Handle::Whole(Engine::new(i, mode == 1))
    }))
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lab_v1_destroy(ptr: *mut Handle) {
    if !ptr.is_null() {
        drop(unsafe { Box::from_raw(ptr) });
    }
}
#[unsafe(no_mangle)]
pub extern "C" fn lab_v1_identity(n: u64) -> u64 {
    n
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn lab_v1_step(
    ptr: *mut Handle,
    action: u32,
    step: u32,
    buf: *mut Change,
    count: usize,
) -> ResultRow {
    if ptr.is_null()
        || buf.is_null()
        || count == 0
        || count > 1000
        || !buf.is_aligned()
        || step > 10000000
    {
        return BAD;
    }
    let (digest, n) = match unsafe { &mut *ptr } {
        Handle::Whole(e) if (action == 15 || action == 17) && count >= TIERS[e.tier].windows => {
            let out = unsafe { std::slice::from_raw_parts_mut(buf, count) };
            e.apply(action as usize, step as usize, out)
        }
        Handle::Layout(t) if action == 12 => (t.step(step as usize), 0),
        _ => return BAD,
    };
    ResultRow {
        digest,
        written: n as u64,
    }
}

pub fn bench(tier: usize) {
    let s = TIERS[tier];
    assert_eq!(size_of::<Change>(), 16);
    let mut changes = vec![Change::default(); s.windows.max(s.agents)];
    for action in 0..18 {
        let p = unsafe { plan(action, tier as i32) };
        let mut engine = Engine::new(tier, action == 13);
        let mut h = 0;
        for r in 0..p.rounds + p.warm {
            if r == p.warm {
                unsafe { bench_plan(action, tier as i32) }
            }
            let t = unsafe { now_ns() };
            for j in 0..p.batch {
                let (mut token, n) =
                    engine.apply(action as usize, (r * p.batch + j) as usize, &mut changes);
                for x in &changes[..n] {
                    token = mix(
                        mix(token, (x.id as u64) << 32 | x.generation as u64),
                        (x.workspace as u64) << 32 | x.value as u64,
                    );
                }
                h = mix(h, token);
            }
            if r >= p.warm {
                unsafe { bench_sample(now_ns() - t) }
            }
        }
        unsafe { bench_end(h, (p.batch * p.rounds) as u64, 0, 0, 0) };
        println!(
            "{{\"check\":{},\"graph\":\"{}\",\"tree\":\"{}\"}}",
            action,
            engine.g.invariant(),
            engine.t.invariant()
        );
    }
}

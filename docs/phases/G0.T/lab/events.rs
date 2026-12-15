use crate::{
    bench_aux, bench_begin, bench_end, bench_sample, consume,
    graph::{Graph, TIERS},
    mix, now_ns,
};
use std::collections::VecDeque;
use std::sync::{Condvar, Mutex};

#[repr(C)]
#[derive(Copy, Clone)]
struct Signal {
    at: u64,
    due: u64,
    tick: u32,
    source: u32,
}
#[derive(Default)]
struct Rings {
    priority: VecDeque<Signal>,
    normal: VecDeque<Signal>,
    done: usize,
    high: usize,
    streak: usize,
    lost: usize,
    missed: usize,
}
struct Inbox {
    state: Mutex<Rings>,
    cv: Condvar,
}
unsafe extern "C" {
    fn feed_start(
        ctx: *const std::ffi::c_void,
        ingest: extern "C" fn(*const std::ffi::c_void, Signal),
        rate: i32,
        flood: i32,
    ) -> i32;
    fn feed_stale() -> i32;
    fn feed_join();
    fn feed_stats(invalid: i32, stale: i32, gaps: i32, resumed: i32, loss: i32, cancelled: i32);
}

extern "C" fn put(ctx: *const std::ffi::c_void, s: Signal) {
    let q = unsafe { &*ctx.cast::<Inbox>() };
    let mut r = q.state.lock().unwrap();
    match s.source {
        3 => r.done += 1,
        2 => {
            if r.priority.len() == 32 {
                r.missed += 1
            } else {
                r.priority.push_back(s)
            }
        }
        _ => {
            if r.normal.len() == 224 {
                r.lost += 1
            } else {
                r.normal.push_back(s)
            }
        }
    }
    r.high = r.high.max(r.priority.len() + r.normal.len());
    q.cv.notify_one();
}

impl Inbox {
    fn next(&self) -> Option<Signal> {
        let mut r = self.state.lock().unwrap();
        while r.priority.is_empty() && r.normal.is_empty() && r.done < 3 {
            r = self.cv.wait(r).unwrap();
        }
        if !r.priority.is_empty() && (r.streak < 8 || r.normal.is_empty()) {
            r.streak += 1;
            return r.priority.pop_front();
        }
        r.streak = 0;
        r.normal.pop_front()
    }
}

pub fn run(tier: usize, mode: &str) {
    let flood = mode == "flood";
    let s = TIERS[tier];
    let rate = [100, 1000, 10000][tier];
    let limit = if flood { 60000 } else { rate * 2 };
    let rings = Rings {
        priority: VecDeque::with_capacity(32),
        normal: VecDeque::with_capacity(224),
        ..Default::default()
    };
    let inbox = Inbox {
        state: Mutex::new(rings),
        cv: Condvar::new(),
    };
    let mut g = Graph::new(s);
    for _ in 0..256 {
        std::hint::black_box(g.lookup(1));
    }
    let mut lag = Vec::with_capacity(limit);
    let mut actions = Vec::with_capacity(limit / 5);
    let mut cached = Vec::with_capacity(limit / 5);
    if mode == "idle" {
        let guard = inbox.state.lock().unwrap();
        unsafe {
            bench_begin(c"idle".as_ptr(), 1);
            let t = now_ns();
            let (guard, _) = inbox
                .cv
                .wait_timeout_while(guard, std::time::Duration::from_secs(12), |state| {
                    state.done == 0
                })
                .unwrap();
            bench_sample(now_ns() - t);
            bench_end(g.lookup(0), 1, 0, 0, 0);
            drop(guard);
        }
        return;
    }
    let mut latest = vec![0u64; s.agents];
    let mut slow = [0u64; 8];
    let (mut held, mut gaps, mut resumed, mut invalid, mut cancelled, mut denied) =
        (0, 0, 0, 0, 0, 0);
    let (mut epoch, mut served, mut h) = (1, 0usize, 0);
    unsafe {
        bench_begin(if flood { c"flood" } else { c"paced" }.as_ptr(), limit);
        assert_eq!(
            feed_start((&raw const inbox).cast(), put, rate as i32, flood as i32),
            limit as i32
        );
    }
    while let Some(signal) = inbox.next() {
        let i = signal.tick as usize;
        let next = if i < 3 * limit / 4 || i % 127 == 1 || i == limit - 2 {
            1
        } else {
            2
        };
        epoch = epoch.max(next);
        if next < epoch {
            invalid += 1
        } else if signal.source == 2 {
            let stale = unsafe { feed_stale() } != 0;
            let status = g.admit(i / 5);
            if status == 3 {
                cancelled += 1
            }
            if status != 4 {
                denied += 1
            }
            let reply = mix(status | ((stale as u64) << 32), g.lookup(i / 5));
            h = mix(h, reply);
            let elapsed = unsafe { now_ns() } - signal.at;
            actions.push(elapsed);
            if stale {
                cached.push(elapsed);
            }
        } else {
            let j = g.reduce(i);
            let v = g.rows[j].value as u64;
            if held == 8 {
                held = 0;
                gaps += 1
            }
            slow[held] = v;
            held += 1;
            if served % 64 == 63 {
                latest[0] = slow[held - 1];
                if gaps > 0 {
                    resumed += 1
                }
                held = 0;
            }
            for (k, slot) in latest.iter_mut().enumerate().skip(1) {
                *slot = v ^ k as u64;
            }
            h = mix(h, latest[i % s.agents]);
        }
        let end = unsafe { now_ns() };
        served += 1;
        unsafe { bench_sample(end - signal.at) }
        lag.push(end.saturating_sub(signal.due));
    }
    unsafe { feed_join() }
    let r = inbox.state.lock().unwrap();
    let dropped = r.lost + r.missed;
    assert_eq!(served + dropped, limit);
    assert!(r.high <= 256 && !actions.is_empty());
    unsafe {
        consume(latest.as_ptr().cast(), latest.len() * 8);
        bench_end(
            h,
            served as u64,
            r.high as i32,
            dropped as i32,
            denied + invalid,
        );
        bench_aux(c"intent".as_ptr(), actions.as_mut_ptr(), actions.len());
        bench_aux(c"scheduled".as_ptr(), lag.as_mut_ptr(), lag.len());
        if !cached.is_empty() {
            bench_aux(c"duringStall".as_ptr(), cached.as_mut_ptr(), cached.len());
        }
        feed_stats(
            invalid,
            cached.len() as i32,
            gaps,
            resumed,
            r.lost as i32,
            cancelled,
        );
    }
}

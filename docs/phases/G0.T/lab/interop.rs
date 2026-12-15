// Same local CF observer on one worker as Interop.swift. Only the arm64 fixture ABI.
use std::{
    cell::Cell,
    ffi::{c_char, c_void},
    mem::transmute,
    ptr::null_mut,
};

type Ref = *mut c_void;
type Delivery = extern "C" fn(Ref, Ref, Ref, Ref, Ref);
type SendObject = unsafe extern "C" fn(Ref, Ref) -> Ref;
type SendInteger = unsafe extern "C" fn(Ref, Ref) -> isize;

#[link(name = "Foundation", kind = "framework")]
#[link(name = "CoreFoundation", kind = "framework")]
#[link(name = "objc")]
unsafe extern "C" {
    fn now_ns() -> u64;
    fn bench_begin(label: *const c_char, n: usize);
    fn bench_sample(ns: u64);
    fn bench_end(sum: u64, n: u64, high: i32, drops: i32, rejects: i32);
    fn pthread_main_np() -> i32;
    fn objc_autoreleasePoolPush() -> Ref;
    fn objc_autoreleasePoolPop(pool: Ref);
    fn objc_getClass(name: *const c_char) -> Ref;
    fn sel_registerName(name: *const c_char) -> Ref;
    fn objc_msgSend();
    fn CFNotificationCenterGetLocalCenter() -> Ref;
    fn CFNotificationCenterAddObserver(
        center: Ref,
        observer: Ref,
        callback: Delivery,
        name: Ref,
        object: Ref,
        behavior: isize,
    );
    fn CFNotificationCenterRemoveObserver(center: Ref, observer: Ref, name: Ref, object: Ref);
    fn CFNotificationCenterPostNotification(
        center: Ref,
        name: Ref,
        object: Ref,
        extra: Ref,
        now: u8,
    );
    fn CFStringCreateWithCString(allocator: Ref, text: *const c_char, encoding: u32) -> Ref;
    fn CFRelease(resource: Ref);
}

struct Receiver {
    info: Ref,
    selector: Ref,
    read: SendInteger,
    count: Cell<u64>,
}
impl Receiver {
    fn check(&self) {
        // -thermalState returns NSInteger, no arguments apart from self and _cmd.
        assert!(unsafe { (self.read)(self.info, self.selector) } >= 0);
    }
}
extern "C" fn delivered(_: Ref, context: Ref, _: Ref, _: Ref, _: Ref) {
    // Synchronous, process-local, only this thread posts. Context lives through removal.
    let r = unsafe { &*context.cast::<Receiver>() };
    assert_eq!(unsafe { pthread_main_np() }, 0);
    r.check();
    r.count.set(r.count.get() + 1);
}
fn trial(name: &std::ffi::CStr, mut work: impl FnMut()) {
    for i in 0..4064 {
        if i == 64 {
            unsafe { bench_begin(name.as_ptr(), 4000) }
        }
        let t = unsafe { now_ns() };
        work();
        if i >= 64 {
            unsafe { bench_sample(now_ns() - t) }
        }
    }
    unsafe { bench_end(4064, 4000, 0, 0, 0) }
}
fn local() {
    // Borrow the singleton in a bounded pool. No retained application objects.
    unsafe {
        assert_eq!(pthread_main_np(), 0);
        let pool = objc_autoreleasePoolPush();
        let class = objc_getClass(c"NSProcessInfo".as_ptr());
        assert!(!class.is_null());
        let send = transmute::<*const (), SendObject>(objc_msgSend as *const ());
        let slot = Receiver {
            info: send(class, sel_registerName(c"processInfo".as_ptr())),
            selector: sel_registerName(c"thermalState".as_ptr()),
            read: transmute::<*const (), SendInteger>(objc_msgSend as *const ()),
            count: Cell::new(0),
        };
        let ptr = std::ptr::from_ref(&slot).cast_mut().cast();
        let center = CFNotificationCenterGetLocalCenter();
        let name = CFStringCreateWithCString(
            null_mut(),
            c"local.qualification.event".as_ptr(),
            0x08000100,
        );
        assert!(!slot.info.is_null() && !center.is_null() && !name.is_null());
        let register =
            || CFNotificationCenterAddObserver(center, ptr, delivered, name, null_mut(), 4);
        let clear = || CFNotificationCenterRemoveObserver(center, ptr, name, null_mut());
        let post = || CFNotificationCenterPostNotification(center, name, null_mut(), null_mut(), 1);
        trial(c"objc", || slot.check());
        trial(c"observe", || {
            register();
            clear()
        });
        post();
        assert_eq!(slot.count.get(), 0);
        register();
        trial(c"notify", post);
        assert_eq!(slot.count.get(), 4064);
        clear();
        post();
        assert_eq!(slot.count.get(), 4064);
        CFRelease(name);
        objc_autoreleasePoolPop(pool);
    }
}

fn main() {
    std::thread::spawn(local).join().unwrap();
}

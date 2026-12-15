"""macOS task counters for a caller-owned tree. No command lines, paths or window data."""
import ctypes as c
import math
import os
import time

lib = c.CDLL(None, use_errno=True)
MIB = 1 << 20
scale = (c.c_uint32 * 2)()
if lib.mach_timebase_info(scale) != 0:
    raise RuntimeError("mach_timebase_info")
NS = scale[0] / scale[1]

# <sys/resource.h> rusage_info_v6. Use the complete buffer even when reading a prefix.
FIELDS = """
user_time system_time pkg_idle_wkups interrupt_wkups pageins wired_size resident_size
phys_footprint proc_start_abstime proc_exit_abstime child_user_time child_system_time
child_pkg_idle_wkups child_interrupt_wkups child_pageins child_elapsed_abstime
diskio_bytesread diskio_byteswritten cpu_time_qos_default cpu_time_qos_maintenance
cpu_time_qos_background cpu_time_qos_utility cpu_time_qos_legacy cpu_time_qos_user_initiated
cpu_time_qos_user_interactive billed_system_time serviced_system_time logical_writes
lifetime_max_phys_footprint instructions cycles billed_energy serviced_energy
interval_max_phys_footprint runnable_time flags user_ptime system_ptime pinstructions
pcycles energy_nj penergy_nj secure_time_in_system secure_ptime_in_system neural_footprint
lifetime_max_neural_footprint interval_max_neural_footprint
""".split()


def usage(pid):
    words = (c.c_uint64 * (2 + len(FIELDS) + 9))()
    if lib.proc_pid_rusage(pid, 6, c.byref(words)) != 0:
        raise ProcessLookupError("task counters unavailable")
    return dict(zip(FIELDS, words[2:]))


def children(pid):
    pids = (c.c_int * 1024)()
    n = lib.proc_listchildpids(pid, pids, c.sizeof(pids))
    if n < 0 or n >= len(pids):
        raise ProcessLookupError("child list unavailable or truncated")
    return list(pids[:n])


def tree(pid):
    result = [pid]
    for p in result:
        result.extend(children(p))
        if len(result) > 512:
            raise RuntimeError("process limit")
    return result


def fds(pid):
    buf = c.create_string_buffer(32768)
    size = lib.proc_pidinfo(pid, 1, 0, buf, len(buf))  # PROC_PIDLISTFDS
    if size <= 0 or size >= len(buf):
        raise ProcessLookupError("descriptor count")
    return size // 8


def stamp(pid):
    return usage(pid)["proc_start_abstime"]


def gone(owned, seconds=3):
    until = time.monotonic() + seconds
    remaining = owned.copy()
    while remaining and time.monotonic() < until:
        for pid, birth in tuple(remaining.items()):
            try:
                if stamp(pid) == birth:
                    continue
            except ProcessLookupError:
                pass
            del remaining[pid]
        if remaining:
            time.sleep(0.02)
    if remaining:
        raise AssertionError(f"{len(remaining)} owned process(es) still present")


def sample(pids):
    return {pid: usage(pid) for pid in pids}


def memory(tasks):
    return {
        label: round(sum(t[field] for t in tasks.values()) / MIB, 3)
        for label, field in [("physMiB", "phys_footprint"), ("rssMiB", "resident_size"),
                             ("sumIndividualPeaksMiB", "lifetime_max_phys_footprint")]
    }


def delta(before, after, elapsed):
    if set(before) != set(after) or not all(
        a["proc_start_abstime"] == after[p]["proc_start_abstime"] for p, a in before.items()
    ):
        raise AssertionError("process cohort changed")

    def diff(*fields):
        return sum(after[p][k] - a[k] for p, a in before.items() for k in fields)

    cpu = diff("user_time", "system_time") * NS / 1e9
    children_cpu = diff("child_user_time", "child_system_time") * NS / 1e9
    return {
        "elapsedS": round(elapsed, 4), "cpuS": round(cpu, 6), "childCpuS": round(children_cpu, 6),
        "corePct": round(cpu * 100 / elapsed, 5),
        "withExitedChildrenPct": round((cpu + children_cpu) * 100 / elapsed, 5),
        "interrupts": diff("interrupt_wkups"), "package": diff("pkg_idle_wkups"),
        "childInterrupts": diff("child_interrupt_wkups"),
        "interruptsPerS": round(diff("interrupt_wkups", "child_interrupt_wkups") / elapsed, 4),
        "taskEnergyMJ": round(diff("energy_nj") / 1e6, 3),
        **memory(after),
    }


def quantiles(values, divisor=1):
    values = sorted(values)
    n = len(values)
    return {"n": n, **{
        name: round(values[math.ceil(n * p / 100) - 1] / divisor, 6)
        for name, p in (("p50", 50), ("p95", 95), ("p99", 99), ("max", 100))
        if n and (p not in (95, 99) or n >= (20 if p == 95 else 100))
    }}


if __name__ == "__main__":
    import resource
    v = usage(os.getpid())
    elapsed = NS * (v["user_time"] + v["system_time"]) / 1e9
    ref = resource.getrusage(resource.RUSAGE_SELF)
    assert abs(elapsed - ref.ru_utime - ref.ru_stime) < 0.01
    assert 1 < memory({0: v})["physMiB"] < 512 and fds(os.getpid()) >= 3
    print("PASS · task time conversion and counter layout smoke check")

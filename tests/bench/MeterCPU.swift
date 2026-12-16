// Opt-in cross-check for the changed CPU time basis. Read no process list
// or bar state. Summarize only the disagreement between the two sources.
import Darwin
import Foundation

private struct PerCore {
    let cores: natural_t
    let busy: UInt64
    let total: UInt64

    init?() {
        var count: mach_msg_type_number_t = 0
        var processors: natural_t = 0
        var buffer: processor_info_array_t?
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processors, &buffer, &count) == KERN_SUCCESS,
              let buffer else { return nil }
        defer {
            let length = vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: buffer)), length)
        }
        guard (1...256).contains(processors), count == processors * UInt32(CPU_STATE_MAX) else { return nil }
        var idle: UInt64 = 0, ticks: UInt64 = 0
        for i in 0..<Int(count) {
            let value = UInt64(UInt32(bitPattern: buffer[i]))
            if i % Int(CPU_STATE_MAX) == Int(CPU_STATE_IDLE) { idle += value }
            ticks += value
        }
        cores = processors
        total = ticks
        busy = ticks - idle
    }

    func percent(since prior: Self) -> Double? {
        guard cores == prior.cores, total > prior.total, busy >= prior.busy,
              busy - prior.busy <= total - prior.total else { return nil }
        return Double(busy - prior.busy) * 100 / Double(total - prior.total)
    }
}

@main
private enum MeterCPU {
    static func main() {
        guard CommandLine.arguments.dropFirst().elementsEqual(["--live"]) else { exit(64) }
        guard var prior = PerCore(), var start = Sensors.cpu() else { exit(1) }
        var differences: [Double] = []
        for _ in 0..<20 {
            guard usleep(2_000_000) == 0, let end = Sensors.cpu(), let current = PerCore(),
                  let measured = end.busy(since: start), let reference = current.percent(since: prior)
            else { exit(1) }
            differences.append(abs(Double(measured) - reference))
            prior = current
            start = end
        }
        let sorted = differences.sorted()
        print("20 two-second intervals · absolute error in percentage points")
        print(String(format: "median %.2f · p95 %.2f · maximum %.2f", (sorted[9] + sorted[10]) / 2,
                     sorted[18], sorted[19]))
    }
}

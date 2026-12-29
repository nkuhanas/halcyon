import AppKit
import KeyboardLink
import KeyboardPolicy

/// Private, with the owner's approval. Turns the built-in display off while the lid stays open, which no public call can do.
/// A missing symbol means the chord does nothing. The change belongs to this process, so macOS undoes it when Input ends.
private enum DisplaySwitch {
    private typealias Enable = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> Int32
    private static let enable: Enable? = {
        guard let process = dlopen(nil, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        defer { dlclose(process) }
        return dlsym(process, "CGSConfigureDisplayEnabled").map { unsafeBitCast($0, to: Enable.self) }
    }()

    static func set(_ display: CGDirectDisplayID, on: Bool) -> Bool {
        var change: CGDisplayConfigRef?
        guard let enable, CGBeginDisplayConfiguration(&change) == .success, let change else { return false }
        guard enable(change, display, on) == 0 else { CGCancelDisplayConfiguration(change); return false }
        return CGCompleteDisplayConfiguration(change, .forAppOnly) == .success
    }
}

@MainActor final class BuiltInDisplay: NSObject {
    var failed: (() -> Void)?
    /// What the last change did, for the status report.
    var report: ((String) -> Void)?
    private var policy = LaptopScreen()
    private var display: CGDirectDisplayID?
    private var look: DispatchWorkItem?
    private let queue = DispatchQueue(label: "io.halcyon.input.display", qos: .userInitiated)

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(changed),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func toggle() {
        let now = displays()
        guard let step = policy.press(laptop: now.laptop, others: now.others, at: KeyChannel.now) else {
            report?("refused: no other display")
            failed?()
            return
        }
        if step == .none { report?("off when the lid opens") }
        perform(step)
    }

    /// No chord can turn it back on any more.
    func release() {
        guard policy.off else { return }
        policy.release()
        perform(.turnOn)
    }

    private func displays() -> (laptop: Bool, others: Int) {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return (false, 0) }
        let active = ids.prefix(Int(count)), own = active.first { CGDisplayIsBuiltin($0) != 0 }
        if let own { display = own }
        return (own != nil, active.filter { CGDisplayIsBuiltin($0) == 0 }.count)
    }

    // One change arrives as several notices.
    @objc private func changed() { if policy.off { observe(after: 0.3) } }

    private func observe(after seconds: Double) {
        look?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let now = displays()
            perform(policy.observe(laptop: now.laptop, others: now.others, at: KeyChannel.now))
        }
        look = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func perform(_ step: LaptopScreen.Step) {
        switch step {
        case .none: return
        case .lookAgain: observe(after: 1)
        case .giveUp:
            report?("on: macOS kept turning it on")
            failed?()
        case .turnOff, .turnOn:
            guard let display else { return }
            let on = step == .turnOn
            queue.async { [weak self] in
                let done = DisplaySwitch.set(display, on: on)
                DispatchQueue.main.async { self?.finished(on: on, done) }
            }
        }
    }

    private func finished(on: Bool, _ done: Bool) {
        report?(done ? (on ? "on" : "off") : "macOS refused to turn it \(on ? "on" : "off")")
        if !done {
            if !on { policy.release() }
            failed?()
        } else if !on {
            // A reply is not proof.
            observe(after: 1.5)
        }
    }
}

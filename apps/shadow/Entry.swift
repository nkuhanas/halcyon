import DesktopPresentation
import Foundation
import HalcyonActivity
import NativeObservation
import WindowInventory

// No implicit activation. Opening the ordinary app window is independent of
// enrolling the read-only source. Its object is created only on an explicit
// choice in the local UI. There is no observer in the offline-only product.
@main
enum ShadowMain {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args == ["--window"] else {
            print("usage: halcyon-shadow --window")
            if !args.isEmpty { exit(64) }
            return
        }
        Activity.start(.shadow)
        PreviewWindow.launch { LocalObserver(deliver: $0) }
    }
}

@MainActor
private final class LocalObserver: ShadowFeed {
    private let reader: NativeSession
    var now: UInt64 { NativeSession.now }

    init(deliver: @escaping @MainActor (DesktopObservation) -> Void) {
        var previous: Cause?
        reader = NativeSession { snapshot in
            let issues = snapshot.inventory.issues
            let cause: Cause
            if issues.contains(.sourceGap) { cause = .gap }
            else if issues.contains(.permissionDenied) { cause = .denied }
            else if issues.contains(.timedOut) { cause = .timeout }
            else if issues.contains(.unresponsive) { cause = .unresponsive }
            else if !snapshot.inventory.coherent { cause = .stale }
            else { cause = .none }
            if previous != cause {
                if cause != .none {
                    Activity.record(.warning, cause == .gap ? .observationGap : .observationPartial, cause)
                } else if previous != nil { Activity.record(.info, .recovered) }
                previous = cause
            }
            deliver(snapshot)
        }
    }

    func start() { Activity.record(.info, .observerStarted); reader.start() }
    func setDemand(_ modules: Set<RailModule>) { reader.setDemand(modules) }
    func refresh() { reader.refresh() }
    func stop() { reader.stop(); Activity.record(.info, .observerStopped) }
}

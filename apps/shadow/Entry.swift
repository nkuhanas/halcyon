import DesktopPresentation
import Foundation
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
        PreviewWindow.launch { LocalObserver(deliver: $0) }
    }
}

@MainActor
private final class LocalObserver: ShadowFeed {
    private let reader: NativeSession
    var now: UInt64 { NativeSession.now }

    init(deliver: @escaping @MainActor (DesktopObservation) -> Void) {
        reader = NativeSession(deliver: deliver)
    }

    func start() { reader.start() }
    func setDemand(_ modules: Set<RailModule>) { reader.setDemand(modules) }
    func refresh() { reader.refresh() }
    func stop() { reader.stop() }
}

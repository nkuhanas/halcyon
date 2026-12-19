import AppKit
import DesktopCore
import DesktopProfile
import OwnerDesktop
import WindowPlanner

extension Rect {
    init?(_ bounds: CGRect) {
        let fields = [bounds.minX, bounds.minY, bounds.width, bounds.height]
        guard fields.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else { return nil }
        self.init(Int(bounds.minX.rounded()), Int(bounds.minY.rounded()),
                  Int(bounds.width.rounded()), Int(bounds.height.rounded()))
        if !valid { return nil }
    }
}

struct DisplayCut: Equatable, Sendable {
    let screens: [Screen]
    let session: SessionID
    let banks: [[Int]]

    @MainActor init(session: SessionID) throws {
        self.session = session
        guard let profile = ProfileSnapshot.installed?.profile else { throw TrialError.incompatible }
        banks = profile.banks
        let monitors = NSScreen.screens
        guard (1...2).contains(monitors.count), let main = monitors.first else { throw TrialError.topology }
        let top = main.frame.maxY
        screens = try monitors.enumerated().map { i, ns in
            guard let number = ns.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  (CGDisplayIsMain(number) != 0) == (i == 0), CGDisplayIsInMirrorSet(number) == 0,
                  ns.backingScaleFactor.rounded() == ns.backingScaleFactor,
                  let bounds = Rect(CGDisplayBounds(number)), let frame = Rect(CGRect(
                    x: ns.frame.minX, y: top - ns.frame.maxY, width: ns.frame.width, height: ns.frame.height)),
                  bounds == frame else { throw TrialError.topology }
            let usable = ns.visibleFrame
            let start = min(usable.maxY, ns.frame.maxY - max(34, ns.safeAreaInsets.top))
            guard let work = Rect(CGRect(x: usable.minX, y: top - start, width: usable.width,
                                         height: start - usable.minY)) else { throw TrialError.topology }
            return try Screen(id: DisplayID(session: session, epoch: 1, generation: UInt64(i + 1)), number: number,
                              builtIn: CGDisplayIsBuiltin(number) != 0, main: i == 0,
                              scale: Int(ns.backingScaleFactor), bounds: bounds, work: work)
        }
        try validate()
    }

    @MainActor func confirmCurrent() throws {
        guard try DisplayCut(session: session) == self else { throw TrialError.topology }
    }

    func validate() throws {
        var active = [CGDirectDisplayID](repeating: 0, count: 3)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(3, &active, &count) == .success, count == screens.count else {
            throw TrialError.topology
        }
        for screen in screens {
            let id = CGDirectDisplayID(screen.panel.number)
            guard active.prefix(Int(count)).contains(id), CGDisplayIsInMirrorSet(id) == 0,
                  (CGDisplayIsMain(id) != 0) == screen.panel.main, Rect(CGDisplayBounds(id)) == screen.bounds
            else { throw TrialError.topology }
        }
    }

    var builtIn: Int? { screens.firstIndex(where: { $0.panel.builtIn }).map { $0 + 1 } }
    func destination(_ n: Int) -> Int {
        let first = builtIn ?? 1
        return banks[0].contains(n) || screens.count == 1 ? first : (first == 1 ? 2 : 1)
    }

    @MainActor func pointer() -> PointerSample? {
        let position = NSEvent.mouseLocation
        let x = Int(position.x.rounded(.down))
        let y = screens[0].bounds.height - Int(position.y.rounded(.up))
        for screen in screens {
            let box = screen.bounds
            if x >= box.x, x < box.right, y >= box.y, y < box.bottom {
                return PointerSample(x * screen.panel.scale, y * screen.panel.scale,
                                     on: screen.panel.id, at: Clock.now)
            }
        }
        return nil
    }
}

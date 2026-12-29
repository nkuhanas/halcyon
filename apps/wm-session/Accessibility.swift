import AppKit
import DesktopProfile
import ApplicationServices
import HalcyonUI
import DesktopCore
import OwnerDesktop
import WindowPlanner

// Every handle is confined to one serial execution lane. Equality of two
// aliases alone is never enough to replace an invalidated element.
final class NativeWindow {
    let id: ManagedWindow
    let number: UInt32
    let life: Lifetime
    let element: AXUIElement
    let initial: Rect
    let numberMatched: Bool
    private let application: NSRunningApplication?
    let bundle: String?
    private(set) lazy var workspaceClient = WorkspaceClient.accepts(application)
    var isStream: Bool { ForegroundGuard(bundle) == .stream }

    static var trusted: Bool { AXIsProcessTrusted() }

    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var answer: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &answer) == .success else { return nil }
        return answer
    }

    static func writable(_ element: AXUIElement, _ name: String) -> Bool {
        var answer = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &answer) == .success && answer.boolValue
    }

    static func frame(_ element: AXUIElement) -> Rect? {
        var pair: CFArray?
        let names = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &pair) == .success,
              let items = pair as? [AnyObject], items.count == 2,
              items.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(items[0] as! AXValue, .cgPoint, &point),
              AXValueGetValue(items[1] as! AXValue, .cgSize, &size) else { return nil }
        return Rect(CGRect(origin: point, size: size))
    }

    private static func ordinary(_ window: AXUIElement) -> Bool {
        // One trip to the application's main thread. Always repeat at
        // dispatch. Never cache eligibility across a slow application call.
        let names = [kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute] as CFArray
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window, names, [], &result) == .success,
              let items = result as? [AnyObject] else { return false }
        return WindowTraits.ordinary(items)
    }

    struct Inventory {
        let handles: [(AXUIElement, Rect)]
        let complete: Bool
    }

    static func windows(_ life: Lifetime, checking: () throws -> Void = {}) throws -> [(AXUIElement, Rect)] {
        let result = try inventory(life, checking: checking)
        guard result.complete else { throw TrialError.inventory }
        return result.handles
    }

    // A transient auxiliary window can lack a frame. Never use an incomplete
    // list for a geometry join. A new surface can still prove its own identity.
    static func inventory(_ life: Lifetime, checking: () throws -> Void) throws -> Inventory {
        try checking()
        guard trusted else { throw TrialError.access }
        let app = AXUIElementCreateApplication(life.pid)
        var list: CFArray?
        let name = kAXWindowsAttribute as CFString
        guard AXUIElementSetMessagingTimeout(app, 0.075) == .success,
              // One extra row detects truncation without racing a separate count.
              AXUIElementCopyAttributeValues(app, name, 0, OwnerDesk.limit + 1, &list) == .success,
              let windows = list as? [AXUIElement], (1...OwnerDesk.limit).contains(windows.count),
              life.current else {
            throw TrialError.inventory
        }
        var readable: [(AXUIElement, Rect)] = []
        for window in windows {
            try checking()
            if AXUIElementSetMessagingTimeout(window, 0.075) == .success, let rect = frame(window) {
                readable.append((window, rect))
            }
        }
        try checking()
        guard life.current else { throw WMFailure.identityChanged }
        return Inventory(handles: readable, complete: readable.count == windows.count)
    }

    private static func joined(_ row: ServerCut.Row, _ server: ServerCut,
                               _ handles: [(AXUIElement, Rect)], _ held: [NativeWindow]) throws -> WindowJoin.Pair {
        guard let same = server.byPID[row.pid] else { throw WMFailure.stale }
        let rows = Dictionary(uniqueKeysWithValues: same.compactMap {
            $0.onScreen && $0.manageable ? ($0.alias, $0.frame) : nil
        })
        var retained: [UInt32: Int] = [:]
        for other in held where other.number != row.alias {
            let indices = handles.indices.filter { CFEqual(handles[$0].0, other.element) }
            let overlaps = rows[other.number]?.matches(row.frame) == true
                || indices.contains { handles[$0].1.matches(row.frame) }
            if !overlaps { continue }
            guard indices.count == 1, let index = indices.first,
                  rows[other.number] == handles[index].1 else { throw WMFailure.ambiguous }
            retained[other.number] = index
        }
        guard let pair = WindowJoin.pair(row.alias, rows: rows, handles: handles.map(\.1), retained: retained)
        else { throw WMFailure.ambiguous }
        return pair
    }

    convenience init(_ row: ServerCut.Row, _ server: ServerCut, _ session: SessionID, generation: UInt64,
                     life: Lifetime, handles: [(AXUIElement, Rect)], retained: [NativeWindow] = [],
                     checking: () throws -> Void = {}) throws {
        try checking()
        guard row.pid == life.pid, life.current, row.manageable, row.onScreen else { throw WMFailure.stale }
        let held = retained.filter { $0.life == life }
        let pair = try Self.joined(row, server, handles, held)
        let (handle, frame) = handles[pair.index]
        if pair.recheck {
            // A second cut must independently produce the same exact binding.
            // AX order can change between reads. Compare the elements.
            let fresh = try Self.windows(life, checking: checking)
            try checking()
            let after = try ServerCut()
            guard after.rows[row.alias] == row,
                  let again = try? Self.joined(row, after, fresh, held),
                  fresh[again.index].1 == frame, CFEqual(handle, fresh[again.index].0)
            else { throw WMFailure.ambiguous }
        }
        try checking()
        try self.init(joined: row, session, generation: generation, life: life, handle: handle, frame: frame)
    }

    // The public match always wins. Only a recent birth can fall back to
    // two exact per-handle number reads. No extension to restart, resume,
    // the stream path or ordinary frame dispatch.
    static func discover(_ row: ServerCut.Row, _ server: ServerCut, _ session: SessionID, generation: UInt64,
                         life: Lifetime, list: Inventory, retained: [NativeWindow], fresh: FreshWindows.Origin?,
                         checking: () throws -> Void) throws -> NativeWindow {
        if list.complete {
            do {
                return try NativeWindow(row, server, session, generation: generation, life: life,
                                        handles: list.handles, retained: retained, checking: checking)
            } catch WMFailure.ambiguous {}
        }
        guard let fresh, fresh.pid == life.pid, fresh.birth == life.birth, fresh.alias == row.alias,
              fresh.live(at: Clock.now), let match = NewWindowNumber(row.alias, frame: row.frame),
              row.pid == life.pid, row.onScreen, row.layer == 0 else { throw WMFailure.ambiguous }
        try checking()
        let first = try match.identify(list.handles, checking: checking)
        let next = try inventory(life, checking: checking)
        let second = try match.identify(next.handles, checking: checking)
        try checking()
        guard match.confirms(first, second, same: { CFEqual(list.handles[$0].0, next.handles[$1].0) }),
              !retained.contains(where: { CFEqual($0.element, next.handles[second].0) }),
              try ServerCut(single: row.alias).rows[row.alias] == row, life.current, fresh.live(at: Clock.now)
        else { throw WMFailure.ambiguous }
        try checking()
        return try NativeWindow(joined: row, session, generation: generation, life: life,
                                handle: next.handles[second].0, frame: next.handles[second].1, numberMatched: true)
    }

    // Restart only. No frame or focus effects. AX order may change across
    // the two enumerations, but each number must resolve to the same element.
    static func reattach(_ group: Reattachment, generations: [UInt32: UInt64], in session: SessionID,
                         server: ServerCut, life: Lifetime, handles: [(AXUIElement, Rect)],
                         until deadline: UInt64) throws -> [NativeWindow] {
        let first = try group.identify(handles, in: server, owner: life, until: deadline)
        guard Clock.now < deadline else { throw WMFailure.stale }
        let fresh = try windows(life) {
            guard Clock.now < deadline else { throw WMFailure.stale }
        }
        let after = try ServerCut()
        let second = try group.identify(fresh, in: after, owner: life, until: deadline)
        guard group.stable(first, second, same: { CFEqual(handles[$0].0, fresh[$1].0) }) else {
            throw WMFailure.identityChanged
        }
        let result = try group.aliases.sorted().map { alias in
            guard Clock.now < deadline, let index = second[alias], let row = after.rows[alias],
                  server.rows[alias] == row, let generation = generations[alias] else { throw WMFailure.stale }
            return try NativeWindow(joined: row, session, generation: generation, life: life,
                                    handle: fresh[index].0, frame: fresh[index].1)
        }
        guard Clock.now < deadline, life.current else { throw WMFailure.stale }
        return result
    }

    private init(joined row: ServerCut.Row, _ session: SessionID, generation: UInt64, life: Lifetime,
                 handle: AXUIElement, frame: Rect, numberMatched: Bool = false) throws {
        guard Self.ordinary(handle), Self.writable(handle, kAXSizeAttribute), Self.writable(handle, kAXPositionAttribute)
        else { throw WMFailure.unsupported }
        self.life = life
        element = handle
        initial = frame
        self.numberMatched = numberMatched
        number = row.alias
        application = NSRunningApplication(processIdentifier: row.pid)
        bundle = application?.bundleIdentifier
        id = ManagedWindow(id: WindowID(session: session, epoch: 1, generation: generation),
                           alias: UInt64(row.alias), process: UInt64(row.pid), birth: life.birth)
        try validate(row)
    }

    private func validate(_ row: ServerCut.Row) throws {
        var actual: pid_t = 0
        guard life.current, row.pid == life.pid, row.alias == number, row.manageable,
              AXUIElementGetPid(element, &actual) == .success, actual == life.pid else {
            throw WMFailure.identityChanged
        }
    }

    func read(_ server: ServerCut) throws -> Rect {
        guard let row = server.rows[number], row.onScreen else { throw WMFailure.missingWindow }
        try validate(row)
        guard let ax = Self.frame(element), ax.matches(row.frame) else { throw WMFailure.noReadback }
        return ax
    }

    // A WindowServer row can survive its owner briefly. Conversely, a
    // minimized or hidden window can retain its original AX handle even
    // when no visible row remains. No title or geometry-based rematching.
    func departure(in server: ServerCut, suspect: Bool) -> Departures.Evidence? {
        let row = server.rows[number]
        let visible = row?.onScreen == true
        let process = try? Lifetime(life.pid)
        let conflict = row.map { $0.pid != life.pid || !$0.manageable } == true || process.map { $0 != life } == true
        let ended = application?.isTerminated == true ||
            (process == nil && NSRunningApplication(processIdentifier: life.pid) == nil)
        var invalid = false
        if !visible && !conflict && !ended && process == life {
            var role: CFTypeRef?
            invalid = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .invalidUIElement
        }
        let matched = visible && !conflict && !ended && process == life &&
            (!suspect || (try? read(server)) != nil)
        return Departures.Evidence.classify(conflict: conflict, visible: visible,
                                             ownerEnded: ended, invalid: invalid, matched: matched)
    }

    func checkHandle(_ handles: [(AXUIElement, Rect)]) throws {
        guard handles.contains(where: { CFEqual($0.0, element) }) else { throw WMFailure.identityChanged }
    }

    static func focused(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(app, 0.065) == .success,
              let window = value(app, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        return (window as! AXUIElement)
    }

    /// A menu can take keys but is never an app's main window.
    var isMain: Bool { Self.value(element, kAXMainAttribute) as? Bool == true }

    func ownsFocus() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == life.pid,
              life.current, let window = Self.focused(life.pid) else { return false }
        return CFEqual(window, element)
    }

    func validateFrame(_ expected: Rect) throws -> Rect {
        let current = try read(ServerCut(single: number))
        guard current.matches(expected), Self.ordinary(element) else { throw WMFailure.drift }
        return current
    }

    // Keep the same application and AX element throughout a move. An
    // ambiguous reply concerns exactly one setter, never the entire frame.
    func write(_ step: FrameSettlement.Step, to: Rect, check: () throws -> Void) throws {
        let key: String
        let value: AXValue?
        switch step {
        case .size:
            var size = CGSize(width: to.width, height: to.height)
            key = kAXSizeAttribute
            value = AXValueCreate(.cgSize, &size)
        case .position, .stage:
            let origin: Rect
            if case .stage(let frame) = step { origin = frame } else { origin = to }
            var point = CGPoint(x: origin.x, y: origin.y)
            key = kAXPositionAttribute
            value = AXValueCreate(.cgPoint, &point)
        }
        guard let value, life.current else { throw WMFailure.identityChanged }
        try check()
        let reply = AXUIElementSetAttributeValue(element, key as CFString, value)
        if reply == .cannotComplete { throw PlatformReply.timedOut }
        guard reply == .success else { throw TrialError.writeRefused }
    }

    /// The one write to a window the WM does not manage: an empty backdrop `EmptySheet` accepted. The caller reads it back.
    static func moveSheet(_ sheet: AXUIElement, to frame: Rect) {
        var point = CGPoint(x: frame.x, y: frame.y)
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(sheet, kAXPositionAttribute as CFString, value)
    }

    /// Makes the WM itself the front app, so its empty-workspace receiver gets the keys.
    static func bringSelfForward() {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }

    private static func part(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = value(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// A window that draws its own frame, as Steam's does, has no close button. Its app's Cmd+W menu command is the
    /// other ordinary way to close it. `noTarget` means the app has the command and it is off.
    private func closeCommand() throws -> AXUIElement {
        let app = AXUIElementCreateApplication(life.pid), until = Clock.now + 300 * Clock.ms
        func parts(_ element: AXUIElement) -> [AXUIElement] {
            guard Clock.now < until, AXUIElementSetMessagingTimeout(element, 0.075) == .success else { return [] }
            return Self.value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard AXUIElementSetMessagingTimeout(app, 0.075) == .success, let bar = Self.part(app, kAXMenuBarAttribute)
        else { throw WMFailure.unsupported }
        // The first menu is Apple's.
        for item in parts(bar).dropFirst().flatMap(parts).flatMap(parts) {
            guard Clock.now < until, AXUIElementSetMessagingTimeout(item, 0.075) == .success else { break }
            guard Self.value(item, kAXMenuItemCmdCharAttribute) as? String == "W",
                  Self.value(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0 else { continue }
            guard Self.value(item, kAXEnabledAttribute) as? Bool == true else { throw WMFailure.noTarget }
            return item
        }
        throw WMFailure.unsupported
    }

    func requestClose(check: () throws -> Void) throws {
        _ = try read(ServerCut(single: number))
        guard ProfileSnapshot.installed?.profile.protects(bundle) == false, ownsFocus(), Self.ordinary(element)
        else { throw WMFailure.unsupported }
        let element = try Self.part(self.element, kAXCloseButtonAttribute) ?? closeCommand()
        guard AXUIElementSetMessagingTimeout(element, 0.075) == .success else { throw WMFailure.unsupported }
        try check()
        guard life.current, AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else {
            throw WMFailure.noReadback
        }
    }

    // Shared by owner attention and resident workspace-local stacking.
    // Raising alone never verifies either placement or window order.
    func validateRaise(expected: Rect? = nil) throws {
        let frame = try read(ServerCut(single: number))
        if let expected, frame != expected { throw WMFailure.drift }
        guard Self.ordinary(element), application?.isTerminated == false, life.current else {
            throw WMFailure.identityChanged
        }
    }

    /// Only opt-in suite windows advertise both operations. AppKit's AX
    /// action keys are opaque and per-instance. Resolve the matching public
    /// descriptions on this element immediately before the request.
    func requestLayer(_ desired: WorkspaceLayer, observed: ServerCut.Row, checking: () throws -> Void) throws {
        guard workspaceClient, observed.alias == number, observed.pid == life.pid,
              observed.manageable, observed.layer != desired.rawValue else { throw WMFailure.refused }
        guard let action = try desired.actionKey(on: element, checking: checking) else { throw WMFailure.refused }
        try validateRaise(expected: observed.frame)
        guard try ServerCut(single: number).rows[number] == observed else { throw WMFailure.drift }
        try checking()
        guard life.current, AXUIElementPerformAction(element, action as CFString) == .success else {
            throw WMFailure.noReadback
        }
    }

    func raise() throws {
        guard life.current, AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success else {
            throw WMFailure.noReadback
        }
    }

    var active: Bool { application?.isActive == true }

    func activate() throws {
        guard life.current, application?.activate(options: []) == true else { throw WMFailure.focusChanged }
    }
}

/// Some apps draw their windows in a helper that macOS lists as an accessory, as Steam does. It counts as its app
/// when its bundle ID extends that of a running regular app. Menu bar apps and system agents stay out.
package enum WindowOwner {
    package static func accepts(_ policy: NSApplication.ActivationPolicy, _ bundle: String?,
                                regular: () -> [String]) -> Bool {
        if policy == .regular { return true }
        guard policy == .accessory, let bundle else { return false }
        return regular().contains { !$0.isEmpty && bundle.hasPrefix($0 + ".") }
    }

    static func accepts(_ app: NSRunningApplication) -> Bool {
        accepts(app.activationPolicy, app.bundleIdentifier) {
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        }
    }
}

// Batch reads may include an AX error value or null per attribute.
// Full-screen and modal are optional. A failed message is not a false flag.
package enum WindowTraits {
    package static func ordinary(_ items: [AnyObject]) -> Bool {
        guard items.count == 4, items[0] as? String == kAXStandardWindowSubrole,
              CFGetTypeID(items[1]) == CFBooleanGetTypeID(), items[1] as? Bool == false else { return false }
        return inactive(items[2]) && inactive(items[3])
    }

    private static func inactive(_ value: AnyObject) -> Bool {
        if CFGetTypeID(value) == CFBooleanGetTypeID() { return value as? Bool == false }
        if value is NSNull { return true }
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var error = AXError.success
        guard AXValueGetValue(value as! AXValue, .axError, &error) else { return false }
        return error == .attributeUnsupported || error == .noValue
    }
}

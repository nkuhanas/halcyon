// View vocabulary shared by interactive presentation, headless replay and rendering.
// Rectangles are display-local, top-left backing pixels. No native handles cross here.
package enum Direction: String, CaseIterable, Sendable {
    case left, down, up, right
}

package enum DesktopAction: Equatable, Sendable {
    case select(Int), switchBank, pick(UInt64), newWindow, close, split(Direction)
    case resize(Int), float, fullscreen, solo, move(Direction), focus(Direction), send(Int)
    case secondary, allocate, revoke, agentArrange, agentFocus, agentFault
    case agentDelay, agentFinish, agentCancel, agentEdit
    case yazi, ghostty, terminal, volume(Int), mute, sleep
    case fault, sourceGap, recover
}

package enum Scenario: String, CaseIterable, Sendable {
    case sandbox = "Workspace"
    case revocation = "Revocation"
    case success = "Success"
    case workflow = "App workflows"
    case recovery = "Recovery"
}

package enum DesktopCommand: Equatable, Sendable {
    case run(DesktopAction)
    case invoke(String)  // registry ID from the palette
    case chord(Int)      // simulated emission number, never a physical event
    case scenario(Scenario), playPause, next, reset, replay, tick, ownerInput
}

package struct SceneRect: Equatable, Sendable {
    package let x, y, width, height: Int
}

package enum AppKind: String, Sendable {
    case editor = "Editor", ghostty = "Ghostty", yazi = "Yazi", notes = "Notes"
    case browser = "Browser", terminal = "tmux", agent = "Agent"
}

package struct SceneWindow: Equatable, Sendable {
    package let id: UInt64
    package let app: AppKind
    package let title, detail: String
    package let frame: SceneRect
    package let selected, floating, fullscreen, solo: Bool
    package var tab: SimulatedYazi.Tab? = nil
    package var divergentFrame: SceneRect? = nil
    package var inputs = 0
}

package enum Freshness: String, Sendable {
    case current, stale, unknown
}

package struct SceneSlot: Equatable, Sendable {
    package let number: Int
    package let focused, visible: Bool
    package let occupancy: Int?
    package let freshness: Freshness
}

package struct SceneDisplay: Equatable, Sendable {
    package let number, generation: UInt64
    package let name, workspace: String
    package let width, height, scale, notch: Int
    package let agent: Bool
    package let slot: Int?
    package let windows: [SceneWindow]
    package let tree: String
}

package enum Module: String, CaseIterable, Sendable {
    case cpu, memory, gpu, disk, volume, network, vpn, clock, battery, sleep, workspaces
}

package struct SceneMetric: Equatable, Sendable {
    package let module: Module
    package let value, detail: String
    package let freshness: Freshness
}

package struct SceneAction: Equatable, Sendable {
    package let id, title, chord: String
    package let enabled: Bool
    package let reason: String?
}

package struct SceneChord: Equatable, Sendable {
    package let position: Int
    package let label, transport, action: String
    package let warning: String?
}

package enum EventStatus: String, Sendable {
    case verified, refused, cancelled, unknown, pending, info
}

package struct SceneEvent: Equatable, Sendable {
    package let tick: Int
    package let status: EventStatus
    package let title, detail: String
}

package struct SceneLease: Equatable, Sendable {
    package let active, suspended, cleanupPending: Bool
    package let generation: UInt64
    package let expires: Int
    package let widget: String?
    package let summary: String
    package let outstanding, quarantined: Int
    package let heldIssue: UInt64?
    package let awaitingReadback: Bool
    let allocationBlocker: DesktopFault?
    package var canAllocate: Bool { allocationBlocker == nil }
    package var allocationReason: String? { allocationBlocker?.description }
    package var needsRecovery: Bool { cleanupPending || quarantined > 0 || allocationBlocker == .uncertain }
}

package struct DesktopScene: Equatable, Sendable {
    package let displays: [SceneDisplay]
    package let slots: [SceneSlot]  // 1...20 in bank order
    package let metrics: [SceneMetric]
    package let outputGeneration: UInt64
    package let lease: SceneLease
    package var actions: [SceneAction] { Registry.descriptors(for: lease) }
    package let chords: [SceneChord]
    package let events: [SceneEvent]  // newest first
    package let scenario: Scenario
    package let tick, length: Int
    package let paused: Bool
    package let selectedSlot: Int
    package let selectedWindow: UInt64?
    package let inputs: EditorInputs
    package var ownerTicks: Int { inputs.delivered }
    package let hud: String?
    package let task: String
}

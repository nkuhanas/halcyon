import Foundation
import OfflineDesktop

func inputAccounting() throws {
    var idle = DesktopSession()
    let queued = idle.editorInput()
    try advance(&idle, to: 10)
    try check(idle.inputs.attempted == 0, "elapsed time fabricated user work")
    idle.deliver(queued)
    try check(idle.inputs.delivered == 1, "elapsed time invalidated attention")
    let stale = idle.editorInput()
    idle.send(.run(.select(9)))
    idle.deliver(stale)
    try check(idle.inputs.delivered == 1 && idle.inputs.superseded == 1, "same-slot action allowed stale input")
    idle.send(.run(.select(6)))
    idle.send(.ownerInput)
    try check(idle.inputs.withheld == 1, "empty workspace")
    idle.send(.run(.select(9)))
    idle.send(.run(.fault))
    idle.send(.ownerInput)
    try check(idle.inputs.withheld == 2, "uncertain receiver")
    idle.send(.run(.recover))
    idle.send(.run(.close))
    idle.send(.ownerInput)
    try check(idle.inputs.withheld == 3 && idle.inputs.attempted == 5 && idle.inputs.delivered == 1,
              "closed editor or replacement")

    var workflow = DesktopSession(scenario: .workflow)
    try advance(&workflow, to: 26)
    var view = workflow.scene
    let editor = view.displays.flatMap(\.windows).first { $0.app == .editor }
    try check(view.inputs.delivered == 4 && view.inputs.attempted == 4 && editor?.inputs == view.inputs.delivered,
              "workflow footer counted elapsed turns")
    try advance(&workflow, to: 42)
    workflow.send(.run(.ghostty))
    try advance(&workflow, to: 50)
    view = workflow.scene
    try check(view.displays.flatMap(\.windows).contains { $0.selected && $0.app == .ghostty },
              "idle turns incorrectly consumed requested attention")
    let selected = view.selectedWindow
    workflow.send(.run(.ghostty))
    workflow.send(.run(.select(9)))
    try advance(&workflow, to: 58)
    try check(workflow.scene.selectedWindow == selected, "same-slot owner navigation lost to delayed launch")
    var broken = DesktopSession(scenario: .workflow)
    try advance(&broken, to: 42)
    let beforeGap = broken.scene.selectedWindow
    broken.send(.run(.sourceGap))
    broken.send(.run(.ghostty))
    broken.send(.run(.recover))
    let current = broken.platformWrites
    try advance(&broken, to: 50)
    try check(broken.platformWrites == current && broken.scene.selectedWindow == beforeGap,
              "launch issued during coverage gap")
    broken.send(.run(.ghostty))
    try advance(&broken, to: 58)
    try check(broken.platformWrites > current && broken.scene.selectedWindow != beforeGap,
              "new post-reconciliation launch blocked")
    let stroke = workflow.editorInput()
    let leaves = workflow.state.trees[nine]?.members
    workflow.send(.run(.ghostty))
    workflow.send(.run(.sourceGap))
    workflow.send(.run(.recover))
    let writes = workflow.platformWrites
    workflow.deliver(stroke)
    try advance(&workflow, to: 66)
    try check(workflow.inputs.superseded == 1 && workflow.platformWrites == writes
              && workflow.state.trees[nine]?.members == leaves && workflow.scene.selectedWindow == selected,
              "pre-gap launch or input survived a provider restart")
    print("PASS · elapsed, attempted, delivered, withheld and superseded input are independent")
}

private struct TraceRow: Encodable {
    let scenario: String
    let turn, attempted, delivered, withheld, superseded: Int
    let outstanding, quarantined, verified, cancelled, unknown: Int
    let outcomes: [String]
}

func inputTrace() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for scenario in Scenario.allCases {
        var session = DesktopSession(scenario: scenario)
        for turn in 1...DesktopSession.duration {
            session.send(.next)
            let scene = session.scene, input = scene.inputs, totals = session.broker.totals
            let row = TraceRow(scenario: scenario.rawValue, turn: turn, attempted: input.attempted,
                               delivered: input.delivered, withheld: input.withheld, superseded: input.superseded,
                               outstanding: scene.lease.outstanding, quarantined: scene.lease.quarantined,
                               verified: totals.verified, cancelled: totals.cancelled, unknown: totals.unknown,
                               outcomes: session.broker.receipts.map { $0.status.rawValue })
            print(String(decoding: try encoder.encode(row), as: UTF8.self))
        }
    }
}

func foldedExpiry() throws {
    for inject in [false, true] {
        var session = DesktopSession()
        session.send(.run(.allocate))
        try advance(&session, to: 99)
        session.send(.run(.select(14)))
        let prior = session.scene.displays[0]
        let navigation = session.state.version.navigation
        try check(prior.slot == 14 && prior.windows.count == 2, "second bank not folded")
        if inject { session.send(.run(.agentFault)) }
        try advance(&session, to: 100)
        if inject {
            try check(session.scene.lease.cleanupPending && !session.activeLease, "expiry skipped fence")
            session.send(.run(.recover))
        }
        let scene = session.scene
        try check(!session.activeLease && scene.lease.widget == nil && scene.displays[0] == prior
                  && scene.displays[1].slot == nil && scene.displays[1].windows.isEmpty
                  && session.state.allocations.isEmpty && session.state.version.navigation == navigation,
                  "expiry moved owner, asserted navigation or leaked private surfaces")
        session.send(.run(.select(15)))
        try check(session.scene.displays[0].slot == 15, "owner pulled off display")
        session.send(.run(.select(14)))
        session.send(.run(.switchBank))
        let returned = session.scene
        try check(returned.displays[0].slot == 9 && returned.displays[1].slot == 14
                  && returned.selectedSlot == 9 && session.state.standby == nil,
                  "explicit bank return did not reflow")
        session.send(.run(.allocate))
        try check(session.activeLease, "expired grant blocked new work")
    }
    print("PASS · folded second-bank attention survives grant expiry and delayed recovery")
}

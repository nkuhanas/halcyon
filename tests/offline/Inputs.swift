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

import Delegation
import WindowPlanner

// Synthetic counts only. Never store a key, character or native event.
package struct EditorInputs: Equatable, Sendable {
    package fileprivate(set) var attempted = 0
    package fileprivate(set) var delivered = 0
    package fileprivate(set) var withheld = 0
    package fileprivate(set) var superseded = 0
}

package struct EditorInput: Sendable {
    fileprivate let receiver: ManagedWindow
    fileprivate let attention: AttentionTicket
}

extension DesktopSession {
    package func editorInput() -> EditorInput {
        EditorInput(receiver: Fixture.window(1), attention: broker.attentionTicket())
    }

    package mutating func deliver(_ input: EditorInput) {
        inputs.attempted += 1
        guard broker.issueAttention(input.attention, {}) else {
            inputs.superseded += 1
            return
        }
        let intended = input.receiver
        let generation = intended.id.generation
        // A fresh attempt is owner activity even when there is no receiver.
        // Never redirect it to a newly selected window or a reused alias.
        guard content[generation]?.kind == .editor, let selectedWindow else {
            inputs.withheld += 1
            return
        }
        guard selectedWindow == intended else {
            inputs.superseded += 1
            return
        }
        let snapshot = platform
        guard snapshot.status.quality == .verified || snapshot.status.quality == .partial,
              !snapshot.uncertainSpaces.contains(state.selected),
              snapshot.confirmed.windows.contains(where: {
                  $0.id == intended.simulated && $0.visibility == .visible && $0.space == state.selected
              }) else {
            inputs.withheld += 1
            return
        }
        inputs.delivered += 1
        content[generation]?.inputs = inputs.delivered
        content[generation]?.detail = "Draft · \(inputs.delivered) inputs"
    }
}

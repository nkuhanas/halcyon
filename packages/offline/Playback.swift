import Delegation
import DesktopCore
import WindowPlanner

extension DesktopSession {
    // Each step is one serialized turn. Expiry and owner revocation win ties
    // with pending work. No synthetic clock is advanced by a render or read.
    mutating func step() {
        guard tick < Self.duration else { paused = true; return }
        tick += 1
        broker.advance(to: UInt64(tick))
        let original = scriptedGrant != nil && scriptedGrant == lease?.generation
        do {
            if grant != nil && !activeLease { try revoke(expired: true) }
            if original && activeLease {
                if scenario == .revocation && tick == 26 { try revoke() }
                if scenario == .success && tick == 90 { try revoke() }
            }
        } catch {
            record(.unknown, "Presentation held", "The grant is fenced. Recover before reallocation.")
        }

        // A blocked lease teardown cannot consume an unrelated owner turn.
        ownerTicks += 1
        broker.ownerIntent()
        if let w = selectedWindow, content[w.id.generation]?.kind == .editor {
            let count = (content[w.id.generation]?.inputs ?? 0) + 1
            content[w.id.generation]?.inputs = count
            content[w.id.generation]?.detail = "Draft · \(count) inputs"
        }
        task.step()
        finishLaunch()
        do {
            switch scenario {
            case .revocation, .success:
                // A scripted callback never borrows a replacement enrollment.
                guard original else { break }
                switch tick {
                case 5 where activeLease: dispatch(.agentArrange)
                case 12 where scenario == .revocation && activeLease: dispatch(.agentFocus)
                case 15 where activeLease: try agentModel(suppressReadback: scenario == .revocation)
                case 22 where activeLease: try secondLayout(hold: scenario == .revocation)
                case 28 where scenario == .revocation: lateCallback()
                case 40 where scenario == .revocation && state.panels.count == 2 && displayGeneration == 2:
                    dispatch(.secondary)
                    scriptedDetach = state.panels.count == 1
                case 54 where scriptedDetach && state.panels.count == 1 && displayGeneration == 2:
                    dispatch(.secondary)
                case 61: try reconcileModel()
                default: break
                }
            case .workflow:
                switch tick {
                case 4: dispatch(.yazi)
                case 10: dispatch(.ghostty)
                case 12: dispatch(.select(14))
                // Only detach the presentation that the scenario created.
                // An owner close, move or replacement supersedes the script.
                case 26 where task.presentation == Fixture.window(3).id
                    && state.trees[Fixture.slot(14)]?.window(Fixture.window(3).id) != nil:
                    dispatch(.terminal)
                case 38: dispatch(.select(9))
                default: break
                }
            case .recovery:
                switch tick {
                case 5: dispatch(.fault)
                case 10: dispatch(.resize(5))
                case 15: dispatch(.recover)
                case 22: dispatch(.resize(5))
                case 30: dispatch(.sourceGap)
                case 38: dispatch(.recover)
                case 45, 60, 75, 90:
                    var facts = FixtureProviders.Conditions()
                    facts.power = tick == 45 ? .battery : (tick == 60 ? .noBattery : .pluggedIn)
                    facts.link = tick != 45
                    facts.tunnel = tick == 60 ? .failed : (tick == 75 ? .starting : .connected)
                    facts.storage = tick == 90
                    facts.highPressure = tick < 75
                    facts.fixedOutput = tick < 75
                    facts.utc = tick < 90
                    providers.observe(facts)
                default: break
                }
            case .sandbox: break
            }
        } catch {
            record(.refused, "Scenario step withheld", String(describing: error))
        }
        if let channel = lease, broker.active(channel), tick.isMultiple(of: 2) {
            broker.updateWidget(channel, text: "Task T · \(min(100, tick * 2))%")
        }
        if tick == Self.duration { paused = true }
    }
}

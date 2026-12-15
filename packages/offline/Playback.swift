import Delegation
import DesktopCore
import WindowPlanner

extension DesktopSession {
    // Never take a later manual fault or a held client transaction as
    // authority for the rescue scheduled by this scenario.
    private var canInject: Bool {
        !activeLease && !cleanupPending && broker.reservations == 0 && broker.quarantined == 0
    }

    private mutating func scheduleFault(_ action: DesktopAction) {
        scriptedRecovery = nil
        guard canInject, platform.completeMembership else { return }
        dispatch(action)
        if !platform.completeMembership { scriptedRecovery = platform.fence }
    }

    private mutating func scheduledRecovery() {
        defer { scriptedRecovery = nil }
        guard canInject, scriptedRecovery == platform.fence else { return }
        dispatch(.recover)
    }

    // Each step is one serialized turn. Expiry and owner revocation win ties
    // with pending work. No synthetic clock is advanced by a render or read.
    mutating func step() {
        guard tick < horizon else { paused = true; return }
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

        // Only a scenario's explicit input schedule can advance editor
        // delivery or supersede an outstanding attention request.
        if tick <= Self.duration, scenario == .revocation || scenario == .success || (scenario == .workflow && tick <= 4) {
            deliver(editorInput())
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
                case 5: scheduleFault(.fault)
                case 10 where canInject && scriptedRecovery == platform.fence: dispatch(.resize(5))
                case 15, 38: scheduledRecovery()
                case 22 where canInject && platform.completeMembership: dispatch(.resize(5))
                case 30: scheduleFault(.sourceGap)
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
        if tick == horizon { paused = true }
    }
}

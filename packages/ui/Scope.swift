import Foundation
import Observation

/// A mounted view owns one scope. Closing it first revokes callbacks, then
/// releases observers and child resources in reverse order, exactly once.
@MainActor
package final class ViewScope {
    private var cleanup = [@MainActor () -> Void]()
    package private(set) var isActive = true
    package init() {}

    package func onClose(_ work: @escaping @MainActor () -> Void) {
        if isActive { cleanup.append(work) } else { work() }
    }

    package func close() {
        guard isActive else { return }
        isActive = false
        let retiring = cleanup
        cleanup.removeAll()
        for release in retiring.reversed() { release() }
    }

    isolated deinit { close() }

    /// Swift Observation tracks just the properties read by this component.
    /// The callback runs after mutation. One burst produces a single update
    /// using the latest values, with no evaluation after the view unmounts.
    package func bind<Value: Equatable>(_ state: @escaping @MainActor () -> Value,
                                        render: @escaping @MainActor (Value) -> Void) {
        guard isActive else { return }
        let binding = Binding(state: state, render: render)
        onClose { binding.cancel() }
        binding.update()
    }
}

@MainActor
private final class Binding<Value: Equatable> {
    private let state: @MainActor () -> Value
    private let render: @MainActor (Value) -> Void
    private var active = true
    private var previous: Value?

    init(state: @escaping @MainActor () -> Value, render: @escaping @MainActor (Value) -> Void) {
        self.state = state
        self.render = render
    }

    func update() {
        guard active else { return }
        let value = withObservationTracking { state() } onChange: { [weak self] in
            DispatchQueue.main.async { self?.update() }
        }
        guard previous != value else { return }
        previous = value
        render(value)
    }

    func cancel() { active = false }
}

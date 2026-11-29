import Foundation
import Observation
import TimerCore

@MainActor
@Observable
final class AppModel {
    private(set) var state: LedgerState
    /// Clock used for display. Only advances while the balance is changing.
    private(set) var now: Date
    private(set) var lastError: String?

    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private var ticker: Timer?

    init(store: StateStore = StateStore(url: StateStore.defaultURL())) {
        self.store = store
        let start = Date()
        self.state = store.load(now: start)
        self.now = start
        updateTicker()
    }

    var balance: Double { state.balance(at: now) }

    // MARK: Actions

    func select(id: UUID) {
        mutate { state, now in try state.activate(id, at: now) }
    }

    func toggleCountdown() {
        mutate { state, now in state.toggleCountdown(at: now) }
    }

    /// Returns a user-facing error message, or nil on success.
    func addTask(name: String, ratioText: String) -> String? {
        guard let ratio = RatioFormat.parse(ratioText) else {
            return AppModel.ratioHint
        }
        return message(for: mutate { state, _ in try state.addTask(name: name, ratio: ratio) })
    }

    func deleteTask(id: UUID) {
        if let error = mutate({ state, now in try state.deleteTask(id, at: now) }) {
            lastError = message(for: error) ?? "Could not delete task."
        }
    }

    /// Returns a user-facing error message, or nil on success.
    func setBalance(text: String) -> String? {
        guard let seconds = TimeFormat.parse(text) else {
            return "Enter H:MM:SS, M:SS, or minutes."
        }
        return message(for: mutate { state, now in try state.setBalance(seconds, at: now) })
    }

    static let ratioHint: String = {
        let limit = Int(Activity.maxRatioMagnitude)
        return "Ratio must be a number between -\(limit) and \(limit)."
    }()

    // MARK: Internals

    /// Applies a change with a single timestamp, then persists only if it succeeded.
    @discardableResult
    private func mutate(_ change: (inout LedgerState, Date) throws -> Void) -> Error? {
        let timestamp = Date()
        var next = state
        do {
            try change(&next, timestamp)
        } catch {
            return error
        }
        now = timestamp
        guard next != state else { return nil }
        state = next
        persist()
        updateTicker()
        return nil
    }

    private func persist() {
        do {
            try store.save(state)
            lastError = nil
        } catch {
            lastError = "Could not save: \(error.localizedDescription)"
        }
    }

    private func message(for error: Error?) -> String? {
        guard let error else { return nil }
        switch error as? LedgerError {
        case .emptyName: return "Name must not be empty."
        case .invalidRatio: return AppModel.ratioHint
        case .invalidBalance: return "Balance must be a finite time."
        case .cannotDeleteBuiltIn: return "Built-in activities cannot be deleted."
        case .unknownActivity: return "That task no longer exists."
        case nil: return error.localizedDescription
        }
    }

    /// Ticks only while the balance is moving, so an idle app does no periodic work.
    private func updateTicker() {
        let moving = state.active.rate != 0
        if moving, ticker == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
                // The model is gone; stop the orphaned timer instead of firing forever.
                guard let self else { return timer.invalidate() }
                MainActor.assumeIsolated { self.now = Date() }
            }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else if !moving, let timer = ticker {
            timer.invalidate()
            ticker = nil
        }
    }
}

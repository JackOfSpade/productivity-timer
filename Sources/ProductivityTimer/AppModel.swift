import AppKit
import Foundation
import Observation
import TimerCore

@MainActor
@Observable
final class AppModel {
    /// The one model shared by the main window, the menu bar and the mini panel.
    static let shared = AppModel()

    private(set) var state: LedgerState
    /// Clock used for display. Only advances while the balance is changing.
    private(set) var now: Date
    private(set) var lastError: String?
    /// States before recent history edits (newest last). Cleared by any other change,
    /// so undo never reverts a task switch.
    private(set) var historyUndo: [LedgerState] = []
    static let maxUndo = 50

    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private let log: AppLogger
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var autosaver: Timer?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?
    @ObservationIgnored private var windowCloseObserver: NSObjectProtocol?
    @ObservationIgnored private var sleepObserver: NSObjectProtocol?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    /// Seconds between autosaves while the balance is moving.
    static let autosaveInterval: TimeInterval = 15

    init(store: StateStore? = nil, logger: AppLogger = .shared) {
        let store = store ?? StateStore(url: StateStore.defaultURL(), logger: logger)
        self.store = store
        self.log = logger
        let start = Date()
        self.state = store.load(now: start)
        self.now = start
        logger.info(
            "model init: store=\(store.url.path) active=\(state.active.name) (\(state.active.id)) tasks=\(state.tasks.count)",
            category: "model")
        let leftRunning = state.active.name
        if state.recoverAfterRestart(now: start) {
            logger.info(
                "recovered: stopped \(leftRunning) left running at last save", category: "model")
            persist()
        }
        updateTicker()
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopAndSave(reason: "app quit") }
        }
        // AppKit's notification is used instead of SwiftUI's `onDisappear`: SwiftUI keeps a
        // `Window` scene's view alive after the red close button, so `onDisappear` never fires.
        // Sheets and panels are ignored so only closing the main window stops the timer.
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            // The block runs on the main queue; the object never leaves the main actor.
            nonisolated(unsafe) let object = note.object
            MainActor.assumeIsolated {
                guard let window = object as? NSWindow,
                    window.sheetParent == nil,
                    !(window is NSPanel),
                    window.title == ProductivityTimerApp.mainWindowTitle
                else { return }
                self?.stopAndSave(reason: "window closed")
            }
        }
        // Balance accrual during sleep is intended; these observers only log it.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.log.info(
                    "system will sleep; active=\(self.state.active.name) (\(self.state.active.id)) balance=\(self.balanceDescription)",
                    category: "model")
                self.persist()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.now = Date()
                self.log.info(
                    "system did wake; active=\(self.state.active.name) balance=\(self.balanceDescription)",
                    category: "model")
            }
        }
    }

    private var balanceDescription: String {
        String(format: "%.1f", balance)
    }

    var balance: Double { state.balance(at: now) }

    // MARK: Actions

    func select(id: UUID) {
        mutate("select") { state, now in
            try state.activate(id, at: now)
        } describe: { "selected activity \($0.active.name) (\($0.active.id))" }
    }

    func toggleCountdown() {
        mutate("toggleCountdown") { state, now in
            state.toggleCountdown(at: now)
        } describe: { "toggled countdown; active=\($0.active.name) (\($0.active.id))" }
    }

    /// Returns a user-facing error message, or nil on success.
    func addTask(name: String, ratioText: String) -> String? {
        guard let ratio = RatioFormat.parse(ratioText) else {
            log.warning("addTask rejected: \(AppModel.ratioHint) (input \"\(ratioText)\")", category: "model")
            return AppModel.ratioHint
        }
        return message(for: mutate("addTask") { state, _ in
            try state.addTask(name: name, ratio: ratio)
        } describe: { next in
            let id = next.tasks.last.map { "\($0.id)" } ?? "?"
            return "added task \"\(name)\" (\(id)) ratio=\(ratio)"
        })
    }

    /// Returns a user-facing error message, or nil on success.
    func editTask(id: UUID, name: String, ratioText: String) -> String? {
        guard let ratio = RatioFormat.parse(ratioText) else {
            log.warning("editTask rejected: \(AppModel.ratioHint) (input \"\(ratioText)\")", category: "model")
            return AppModel.ratioHint
        }
        let old = state.tasks.first { $0.id == id }
        return message(for: mutate("editTask") { state, now in
            try state.editTask(id, name: name, ratio: ratio, at: now)
        } describe: { next in
            let newName = next.tasks.first { $0.id == id }?.name ?? name
            return "edited task (\(id)) name \"\(old?.name ?? "?")\" -> \"\(newName)\", ratio \(old?.ratio ?? 0) -> \(ratio)"
        })
    }

    /// Reorders user tasks without changing their timing or ledger history.
    func reorderTasks(ids: [UUID]) {
        guard ids.count == state.tasks.count,
              Set(ids).count == ids.count,
              Set(ids) == Set(state.tasks.map(\.id))
        else { return }

        mutate("reorderTasks") { state, _ in
            let tasksByID = Dictionary(uniqueKeysWithValues: state.tasks.map { ($0.id, $0) })
            state.tasks = ids.compactMap { tasksByID[$0] }
        } describe: { _ in "reordered tasks" }
    }

    func deleteTask(id: UUID) {
        let name = state.tasks.first { $0.id == id }?.name ?? "?"
        if let error = mutate("deleteTask", { state, now in
            try state.deleteTask(id, at: now)
        }, describe: { _ in "deleted task \(name) (\(id))" }) {
            lastError = message(for: error) ?? "Could not delete task."
        }
    }

    /// Returns a user-facing error message, or nil on success.
    func setBalance(text: String) -> String? {
        guard let seconds = TimeFormat.parse(text) else {
            let hint = "Enter H:MM:SS, M:SS, or minutes."
            log.warning("setBalance rejected: \(hint) (input \"\(text)\")", category: "model")
            return hint
        }
        return message(for: mutate("setBalance", undoable: true) { state, now in
            try state.setBalance(seconds, at: now)
        } describe: { _ in "balance set to \(seconds) seconds" })
    }

    // MARK: Bank

    /// The wage banked time is valued at. Updated by hand; see `WageRate.current`.
    let wage = WageRate.current

    var bankedDollars: Double { state.bankedDollars(at: wage) }

    /// True once the wage's next known change has passed (plus a buffer).
    var wageNeedsReview: Bool { wage.needsReview(at: Date()) }

    /// Returns a user-facing error message, or nil on success. `nil` text banks all
    /// free time.
    func bankTime(text: String?) -> String? {
        var seconds: Double?
        if let text {
            guard let parsed = TimeFormat.parse(text), parsed > 0 else {
                return "Enter time as H:MM:SS, M:SS, or minutes."
            }
            seconds = parsed
        }
        let wage = wage
        return message(for: mutate("bankTime") { state, now in
            try state.bankTime(seconds ?? state.balance(at: now), rate: wage, at: now)
        } describe: { next in
            let e = next.bankLog.last
            return "banked \(e?.seconds ?? 0)s = \(MoneyFormat.format(e?.dollars ?? 0)) @ \(wage.hourly)/h"
        })
    }

    /// Returns a user-facing error message, or nil on success. `nil` text withdraws everything.
    func withdraw(text: String?) -> String? {
        let dollars: Double
        if let text {
            guard let parsed = MoneyFormat.parse(text) else {
                return "Enter a dollar amount like 12.50."
            }
            dollars = parsed
        } else {
            dollars = bankedDollars
        }
        let wage = wage
        return message(for: mutate("withdraw") { state, now in
            try state.withdraw(dollars: dollars, rate: wage, at: now)
        } describe: { next in
            let e = next.bankLog.last
            return "withdrew \(MoneyFormat.format(e?.dollars ?? 0)) = \(e?.seconds ?? 0)s @ \(wage.hourly)/h"
        })
    }

    /// Returns a user-facing error message, or nil on success.
    func spend(text: String, note: String) -> String? {
        guard let dollars = MoneyFormat.parse(text) else {
            return "Enter a dollar amount like 12.50."
        }
        let wage = wage
        return message(for: mutate("spend") { state, now in
            try state.spend(dollars: dollars, note: note, rate: wage, at: now)
        } describe: { next in
            let e = next.bankLog.last
            return "spent \(MoneyFormat.format(e?.dollars ?? 0)) (\(e?.seconds ?? 0)s) on \"\(note)\""
        })
    }

    // MARK: History

    /// Refreshes the display clock, e.g. when the history sheet opens while idle.
    func refreshNow() { now = Date() }

    func setHistoryActivity(_ activityID: UUID, forSegmentStarting start: Date) {
        historyEdit("setHistoryActivity") { state, _ in
            try state.setHistoryActivity(activityID, forSegmentStarting: start)
        } describe: { next in
            "history: segment at \(start) set to \(next.activity(withID: activityID)?.name ?? "?")"
        }
    }

    /// nil keeps a bound; a nil end keeps the running segment running.
    func setHistorySegmentTimes(startingAt start: Date, start newStart: Date?, end newEnd: Date?) {
        historyEdit("setHistorySegmentTimes") { state, now in
            try state.setHistorySegmentTimes(
                startingAt: start, start: newStart, end: newEnd, now: now)
        } describe: { _ in
            "history: segment at \(start) set to \(newStart.map { "\($0)" } ?? "same start") – \(newEnd.map { "\($0)" } ?? "same end")"
        }
    }

    var canUndoHistory: Bool { !historyUndo.isEmpty }

    func undoHistoryEdit() {
        guard let previous = historyUndo.popLast() else { return }
        let before = balanceDescription
        state = previous
        now = Date()
        log.info("history: undo; balance \(before) -> \(balanceDescription)", category: "model")
        persist()
        updateTicker()
    }

    func removeAdjustment(_ id: UUID) {
        historyEdit("removeAdjustment") { state, _ in
            try state.removeAdjustment(id)
        } describe: { _ in "history: removed balance adjustment \(id)" }
    }

    private func historyEdit(
        _ action: String,
        _ change: (inout LedgerState, Date) throws -> Void,
        describe: (LedgerState) -> String
    ) {
        let before = balanceDescription
        if let error = mutate(action, undoable: true, change, describe: { next in
            "\(describe(next)); balance \(before) -> \(String(format: "%.1f", next.balance(at: Date())))"
        }) {
            lastError = message(for: error) ?? "Could not edit history."
        }
    }

    static let ratioHint: String = {
        let limit = Int(Activity.maxRatioMagnitude)
        return "Ratio must be a number between -\(limit) and \(limit)."
    }()

    // MARK: Internals

    /// Applies a change with a single timestamp, then persists only if it succeeded.
    @discardableResult
    private func mutate(
        _ action: String,
        undoable: Bool = false,
        _ change: (inout LedgerState, Date) throws -> Void,
        describe: (LedgerState) -> String
    ) -> Error? {
        let timestamp = Date()
        var next = state
        do {
            try change(&next, timestamp)
        } catch {
            let text = message(for: error) ?? error.localizedDescription
            log.warning("\(action) failed: \(text)", category: "model")
            return error
        }
        now = timestamp
        guard next != state else { return nil }
        if undoable {
            historyUndo.append(state)
            if historyUndo.count > Self.maxUndo { historyUndo.removeFirst() }
        } else if !historyUndo.isEmpty {
            historyUndo.removeAll()
        }
        state = next
        log.info(describe(next), category: "model")
        persist()
        updateTicker()
        return nil
    }

    /// Stops a running activity, settles the balance and saves.
    func stopAndSave(reason: String) {
        let active = state.active
        if active.id != Activity.noneID {
            mutate("stop") { state, now in
                state.stop(at: now)
            } describe: { _ in "stopped \(active.name) (\(reason))" }
        } else {
            now = Date()
            persist()
            log.debug("stopAndSave (\(reason)): nothing running; state saved", category: "model")
        }
    }

    /// Saves a copy stamped with `lastSeen`; the observed `state` is not mutated.
    private func persist(at timestamp: Date = Date()) {
        do {
            var copy = state
            copy.lastSeen = timestamp
            try store.save(copy)
            lastError = nil
        } catch {
            log.error("persist failed: \(error.localizedDescription)", category: "model")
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
        case .cannotEditBuiltIn: return "Built-in activities cannot be edited."
        case .unknownActivity: return "That task no longer exists."
        case .invalidHistoryEdit: return "That history entry changed; try again."
        case .invalidAmount: return "Enter an amount greater than zero."
        case .notEnoughFreeTime: return "You don't have that much free time."
        case .notEnoughBanked: return "The bank doesn't hold that much."
        case .bankAdjustmentLocked: return "Bank transfers can't be removed; withdraw instead."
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
            log.debug("ticker started", category: "model")
        } else if !moving, let timer = ticker {
            timer.invalidate()
            ticker = nil
            log.debug("ticker stopped", category: "model")
        }

        if moving, autosaver == nil {
            let timer = Timer(timeInterval: Self.autosaveInterval, repeats: true) { [weak self] timer in
                guard let self else { return timer.invalidate() }
                MainActor.assumeIsolated { self.persist() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            autosaver = timer
            log.debug("autosaver started", category: "model")
        } else if !moving, let timer = autosaver {
            timer.invalidate()
            autosaver = nil
            log.debug("autosaver stopped", category: "model")
        }
    }
}

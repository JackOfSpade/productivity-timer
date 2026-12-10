import SwiftUI
import TimerCore

/// Editable history of the free-time balance. Shown in place of the task tiles while
/// the header's history button is on.
struct HistoryPanel: View {
    let model: AppModel
    let onDone: () -> Void
    @Environment(\.uiScale) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            HStack(spacing: 12 * s) {
                Text("History").font(.system(size: 22 * s, weight: .bold))
                    .help("Changing history recalculates the balance. Shortening an entry leaves None, which you can change to another activity. The last 14 days can be edited; deleted tasks keep their ratio until replaced.")
                Spacer()
                Button {
                    model.undoHistoryEdit()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(ScaledButtonStyle(scale: s))
                .disabled(!model.canUndoHistory)
                .keyboardShortcut("z", modifiers: .command)
                .help("Undo the last history or balance edit (⌘Z)")
                Button("Done", action: onDone)
                    .buttonStyle(ScaledButtonStyle(prominent: true, scale: s))
            }
            HStack(spacing: 10 * s) {
                Text("Time").frame(width: HistoryColumns.time * s, alignment: .leading)
                Text("Activity").frame(minWidth: 140 * s, maxWidth: .infinity, alignment: .leading)
                Text("Duration").frame(width: 70 * s, alignment: .trailing)
                Text("Change").frame(width: 84 * s, alignment: .trailing)
                Text("Balance").frame(width: 84 * s, alignment: .trailing)
            }
            .font(.system(size: 10 * s, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8 * s)
            // Re-render periodically so the running segment's duration stays current
            // even when the model clock is idle.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HistoryList(model: model, now: max(model.now, context.date))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { model.refreshNow() }
    }
}

/// History rows grouped by day (newest first), each day with a 24-hour bar.
private struct HistoryList: View {
    let model: AppModel
    let now: Date
    @Environment(\.uiScale) private var s

    private struct Day: Identifiable {
        let start: Date
        var entries: [HistoryEntry]
        var id: Date { start }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8 * s, pinnedViews: [.sectionHeaders]) {
                ForEach(days()) { day in
                    Section {
                        VStack(spacing: 0) {
                            ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                                entryView(
                                    entry, isNewest: index == 0,
                                    isOldest: index == day.entries.count - 1)
                                    .padding(.horizontal, 8 * s)
                                    .padding(.vertical, 4 * s)
                                    .background(index.isMultiple(of: 2) ? Color.primary.opacity(0.04) : .clear)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8 * s))
                    } header: {
                        DayHeader(day: day.start)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// A segment row with the manual changes made during it listed beneath, newest first.
    private func entryView(_ entry: HistoryEntry, isNewest: Bool, isOldest: Bool) -> some View {
        VStack(spacing: 2 * s) {
            SegmentRow(
                model: model, segment: entry.segment, isOpen: entry.isOpen,
                balanceAfter: entry.balanceAfter,
                isOldestOfDay: isOldest, isNewestOfDay: isNewest)
            ForEach(entry.adjustments.reversed()) { adj in
                AdjustmentRow(
                    model: model, adjustment: adj.adjustment,
                    balanceAfter: adj.balanceAfter)
            }
        }
    }

    /// Entries newest first, grouped by the day their segment starts on.
    private func days() -> [Day] {
        let cal = Calendar.current
        var result: [Day] = []
        for entry in model.state.historyEntries(at: now).reversed() {
            let day = cal.startOfDay(for: entry.segment.start)
            if result.last?.start == day {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(Day(start: day, entries: [entry]))
            }
        }
        return result
    }
}

/// Day title, pinned above that day's rows.
private struct DayHeader: View {
    let day: Date
    @Environment(\.uiScale) private var s

    var body: some View {
        Text(title)
            .font(.system(size: 13 * s, weight: .bold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4 * s)
            .padding(.horizontal, 8 * s)
            .background(.background)
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

enum HistoryColumns {
    static let time: Double = 250
}

/// One segment. Start and end are edited as a draft, previewed, and applied with ✓,
/// because growing a segment overwrites its neighbours.
private struct SegmentRow: View {
    let model: AppModel
    let segment: HistorySegment
    let isOpen: Bool
    let balanceAfter: Double
    let isOldestOfDay: Bool
    let isNewestOfDay: Bool

    @State private var draftStart: Date?
    @State private var draftEnd: Date?
    @Environment(\.uiScale) private var s

    private var isEditing: Bool { draftStart != nil || draftEnd != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 2 * s) {
            HStack(spacing: 10 * s) {
                timeEditor
                    // Rows whose pickers show dates take the room they need.
                    .frame(minWidth: HistoryColumns.time * s, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)

                ActivityPicker(
                    model: model,
                    selection: Binding(
                        get: { segment.activity },
                        set: { activity in
                            guard activity != segment.activity else { return }
                            model.setHistoryActivity(activity.id, forSegmentStarting: segment.start)
                        }
                    ),
                    extra: model.state.activity(withID: segment.activity.id) == segment.activity
                        ? nil : segment.activity
                )
                .frame(minWidth: 140 * s, maxWidth: .infinity)

                Text(DurationFormat.format(segment.duration))
                    .foregroundStyle(.secondary)
                    .frame(width: 70 * s, alignment: .trailing)
                Text(DurationFormat.signed(segment.delta))
                    .foregroundStyle(segment.delta < 0 ? .red : (segment.delta > 0 ? .green : .secondary))
                    .frame(width: 84 * s, alignment: .trailing)
                Text(TimeFormat.format(balanceAfter))
                    .bold()
                    .frame(width: 84 * s, alignment: .trailing)
            }
            .font(.system(size: 13 * s))
            .controlSize(s.controlSize)
            .frame(minHeight: 26 * s)
            if isEditing {
                preview
                    .font(.system(size: 11 * s))
                    .padding(.leading, 4 * s)
            }
        }
        .monospacedDigit()
        .padding(isEditing ? 4 * s : 0)
        .background(
            RoundedRectangle(cornerRadius: 6 * s)
                .stroke(Color.accentColor, lineWidth: isEditing ? 1.5 * s : 0)
        )
        // Not `segment` itself: the running segment's end moves every tick.
        .onChange(of: segment.start) { cancel() }
        .onChange(of: segment.activity) { cancel() }
    }

    private var timeEditor: some View {
        HStack(spacing: 4 * s) {
            timePicker(
                "Start",
                Binding(
                    get: { draftStart ?? segment.start },
                    set: {
                        draftStart = Self.minute($0) == Self.minute(segment.start) ? nil : Self.minute($0)
                    }),
                showDate: startShowsDate, latest: latestStart)
            Text("–")
            if isOpen && draftEnd == nil {
                Button("now") {
                    // Start editing the end of the running segment from the current minute.
                    draftEnd = Self.minute(Date())
                }
                .buttonStyle(.borderless)
                .bold()
                .help("Set when this ended (the time after it becomes None)")
            } else {
                timePicker(
                    "End",
                    Binding(
                        get: { draftEnd ?? segment.end },
                        set: {
                            let same = !isOpen && Self.minute($0) == Self.minute(segment.end)
                            draftEnd = same ? nil : Self.minute($0)
                        }),
                    showDate: endShowsDate, latest: Date())
            }
            if isEditing {
                Button(action: apply) { Image(systemName: "checkmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .disabled(result == nil)
                    .keyboardShortcut(.defaultAction)
                    .help("Apply (Return)")
                Button(action: cancel) { Image(systemName: "arrow.uturn.backward.circle") }
                    .buttonStyle(.borderless)
                    .help("Discard this change")
            }
        }
    }

    /// Edited times are whole minutes, so "4:30" never keeps an old boundary's seconds.
    static func minute(_ date: Date) -> Date {
        Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
    }

    private var multiDay: Bool {
        !Calendar.current.isDate(segment.start, inSameDayAs: segment.end)
    }
    /// The start can cross midnight into the previous day for the day's first row.
    private var startShowsDate: Bool { multiDay || isOldestOfDay }
    /// The end can cross into the next day for a past day's last row.
    private var endShowsDate: Bool {
        multiDay || (isNewestOfDay && !Calendar.current.isDateInToday(segment.start))
    }

    /// A start must leave at least a minute before the end (or now, when running).
    private var latestStart: Date {
        let end = draftEnd ?? (isOpen ? Date() : segment.end)
        return max(segment.start, Self.minute(end.addingTimeInterval(-1)))
    }

    /// Nothing can be placed after now; the last entry always runs up to now.
    private func timePicker(
        _ label: String, _ value: Binding<Date>, showDate: Bool, latest: Date
    ) -> some View {
        let earliest = model.state.historyStart
        return ScaledTimeField(
            value: value, range: earliest...max(earliest, latest), showDate: showDate, scale: s)
            .help(label == "Start" ? "When this started" : "When this ended")
    }

    /// The state the draft would produce, or nil if it is not a valid edit.
    private var result: LedgerState? {
        var copy = model.state
        do {
            try copy.setHistorySegmentTimes(
                startingAt: segment.start, start: draftStart, end: draftEnd, now: Date())
            return copy
        } catch {
            return nil
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let next = result {
            let now = Date()
            let before = model.state.balance(at: now)
            let after = next.balance(at: now)
            let change = HistoryChangeSummary.compare(
                before: model.state.timeline(at: now), after: next.timeline(at: now),
                editedStart: segment.start)
            HStack(spacing: 6) {
                Text("Balance \(TimeFormat.format(before)) → \(TimeFormat.format(after))")
                if !change.replaced.isEmpty {
                    Text("· replaces \(change.replaced.joined(separator: ", "))")
                        .foregroundStyle(.orange)
                }
                if !change.shortened.isEmpty {
                    Text("· shortens \(change.shortened.joined(separator: ", "))")
                        .foregroundStyle(.orange)
                }
                if change.noneDelta >= 60 {
                    Text("· leaves \(DurationFormat.format(change.noneDelta)) of None")
                        .foregroundStyle(.secondary)
                } else if change.noneDelta <= -60 {
                    Text("· fills \(DurationFormat.format(-change.noneDelta)) of None")
                        .foregroundStyle(.secondary)
                }
                if next == model.state {
                    Text("· no change").foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        } else {
            Text(invalidReason).foregroundStyle(.red)
        }
    }

    private var invalidReason: String {
        let start = draftStart ?? segment.start
        let end = draftEnd ?? (isOpen ? Date() : segment.end)
        if end <= start { return "The end must be after the start." }
        return "The new times must overlap the current ones. To place it elsewhere, shorten its neighbours and change the None they leave."
    }

    private func apply() {
        guard result != nil else { return }
        let start = draftStart, end = draftEnd
        cancel()
        model.setHistorySegmentTimes(startingAt: segment.start, start: start, end: end)
    }

    private func cancel() {
        draftStart = nil
        draftEnd = nil
    }
}

private struct AdjustmentRow: View {
    let model: AppModel
    let adjustment: BalanceAdjustment
    let balanceAfter: Double
    @Environment(\.uiScale) private var s

    var body: some View {
        HStack(spacing: 10 * s) {
            HStack(spacing: 4 * s) {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(.secondary)
                Text(adjustment.at, format: .dateTime.hour().minute())
            }
            .padding(.leading, 12 * s)
            .frame(width: HistoryColumns.time * s, alignment: .leading)
            HStack(spacing: 6 * s) {
                switch adjustment.kind {
                case .manual:
                    Image(systemName: "pencil")
                    Text("Balance set manually")
                    Button {
                        model.removeAdjustment(adjustment.id)
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this manual change")
                    .accessibilityLabel("Remove manual balance change")
                case .bankDeposit:
                    Image(systemName: "banknote")
                    Text("Moved to bank")
                        .help("Undo by withdrawing from the bank")
                case .bankWithdrawal:
                    Image(systemName: "banknote")
                    Text("Withdrawn from bank")
                }
            }
            .foregroundStyle(.secondary)
            .frame(minWidth: 140 * s, maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 70 * s)
            Text(DurationFormat.signed(adjustment.delta))
                .foregroundStyle(.secondary)
                .frame(width: 84 * s, alignment: .trailing)
            Text(TimeFormat.format(balanceAfter))
                .bold()
                .frame(width: 84 * s, alignment: .trailing)
        }
        .monospacedDigit()
        .font(.system(size: 12 * s))
        .frame(minHeight: 22 * s)
    }
}

/// Picks from the existing activities, selecting by `Activity` snapshot so a segment
/// recorded with a superseded ratio differs from the task's current entry. `extra`
/// adds the segment's own snapshot when it is not a current activity: a deleted task
/// ("deleted") or a task whose ratio has since been edited ("earlier ratio"). Choosing
/// the current task adopts its current ratio.
private struct ActivityPicker: View {
    let model: AppModel
    @Binding var selection: Activity
    let extra: Activity?
    @Environment(\.uiScale) private var s

    var body: some View {
        ScaledChoiceButton(
            options: model.state.allActivities, extra: extra, selection: $selection,
            title: { $0 == extra ? extraLabel($0) : label($0) }, scale: s)
    }

    private func extraLabel(_ a: Activity) -> String {
        let ratio = RatioFormat.format(a.ratio)
        if model.state.activity(withID: a.id) == nil {
            return "\(a.name) (deleted, \(ratio))"
        }
        return "\(a.name)  \(ratio) (earlier ratio)"
    }

    private func label(_ a: Activity) -> String {
        switch a.kind {
        case .countdown: return "Free time"
        case .none: return "None"
        case .task: return "\(a.name)  \(RatioFormat.format(a.ratio))"
        }
    }
}

enum DurationFormat {
    /// "2h 05m", "12m", "45s".
    static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.towardZero))
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return "\(h)h \(m < 10 ? "0" : "")\(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(total)s"
    }

    static func signed(_ seconds: Double) -> String {
        if seconds.rounded(.towardZero) == 0 { return "±0" }
        return (seconds > 0 ? "+" : "") + TimeFormat.format(seconds)
    }
}

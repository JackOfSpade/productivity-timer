import SwiftUI
import TimerCore

/// Editable history of the free-time balance. Shown in place of the task tiles while
/// the header's history button is on.
struct HistoryPanel: View {
    let model: AppModel
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("History").font(.title2.bold())
                    .help("Changing history recalculates the balance. The last 14 days can be edited; deleted tasks keep their ratio until replaced.")
                InsertSwitchForm(model: model)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                Button {
                    model.undoHistoryEdit()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.canUndoHistory)
                .keyboardShortcut("z", modifiers: .command)
                .help("Undo the last history or balance edit (⌘Z)")
                Button("Done", action: onDone)
            }
            HStack(spacing: 10) {
                Color.clear.frame(width: 5, height: 1)
                Text("Time").frame(width: HistoryColumns.time, alignment: .leading)
                Text("Activity").frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                Text("Duration").frame(width: 70, alignment: .trailing)
                Text("Change").frame(width: 84, alignment: .trailing)
                Text("Balance").frame(width: 84, alignment: .trailing)
            }
            .font(.caption.bold())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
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

/// "At [time] I switched to [activity]": splits the segment containing that time.
private struct InsertSwitchForm: View {
    let model: AppModel
    @State private var time = Date()
    @State private var activityID = Activity.noneID

    var body: some View {
        HStack(spacing: 8) {
            Text("At")
            DatePicker(
                "Time",
                selection: $time,
                in: model.state.historyStart...max(model.state.historyStart, Date()),
                displayedComponents: [.date, .hourAndMinute]
            )
            .labelsHidden()
            Text("I switched to")
            ActivityPicker(model: model, selection: $activityID, extra: nil)
                .frame(minWidth: 140, maxWidth: .infinity)
            Button("Add") {
                model.insertHistorySwitch(at: min(time, Date()), to: activityID)
            }
        }
        .onAppear {
            time = Date()
            activityID = model.state.activeID
        }
    }
}

/// History rows grouped by day (newest first), each day with a 24-hour bar.
private struct HistoryList: View {
    let model: AppModel
    let now: Date

    private struct Day: Identifiable {
        let start: Date
        var entries: [HistoryEntry]
        var id: Date { start }
    }

    var body: some View {
        let segments = model.state.timeline(at: now)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                ForEach(days()) { day in
                    Section {
                        VStack(spacing: 0) {
                            ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                                entryView(
                                    entry, isNewest: index == 0,
                                    isOldest: index == day.entries.count - 1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(index.isMultiple(of: 2) ? Color.primary.opacity(0.04) : .clear)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } header: {
                        DayHeader(
                            model: model, day: day.start, entries: day.entries,
                            segments: segments, now: now)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// A segment row with the manual changes made during it listed beneath, newest first.
    private func entryView(_ entry: HistoryEntry, isNewest: Bool, isOldest: Bool) -> some View {
        let stripe = ActivityColor.color(for: entry.segment.activity, in: model.state)
        return VStack(spacing: 2) {
            SegmentRow(
                model: model, segment: entry.segment, isOpen: entry.isOpen,
                balanceAfter: entry.balanceAfter,
                isOldestOfDay: isOldest, isNewestOfDay: isNewest)
            ForEach(entry.adjustments.reversed()) { adj in
                AdjustmentRow(
                    model: model, adjustment: adj.adjustment,
                    balanceAfter: adj.balanceAfter, stripe: stripe)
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

/// Day title, earned/used totals and a 24-hour bar of that day's activities.
private struct DayHeader: View {
    let model: AppModel
    let day: Date
    let entries: [HistoryEntry]
    let segments: [HistorySegment]
    let now: Date

    var body: some View {
        let (earned, used, adjusted) = totals
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .frame(width: HistoryColumns.time + 15, alignment: .leading)
            DayBar(model: model, day: day, segments: segments, now: now)
            VStack(alignment: .trailing, spacing: 0) {
                if earned > 0 {
                    Text(DurationFormat.signed(earned)).foregroundStyle(.green)
                        .help("Earned")
                }
                if used < 0 {
                    Text(DurationFormat.signed(used)).foregroundStyle(.red)
                        .help("Used")
                }
                if adjusted != 0 {
                    Text(DurationFormat.signed(adjusted)).foregroundStyle(.secondary)
                        .help("Set manually")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .frame(width: 84, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(.background)
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private var totals: (Double, Double, Double) {
        var earned = 0.0, used = 0.0, adjusted = 0.0
        for entry in entries {
            let delta = entry.segment.delta
            if delta > 0 { earned += delta } else { used += delta }
            adjusted += entry.adjustments.reduce(0) { $0 + $1.adjustment.delta }
        }
        return (earned, used, adjusted)
    }
}

/// Midnight-to-midnight strip coloured by activity, with hour ticks.
private struct DayBar: View {
    let model: AppModel
    let day: Date
    let segments: [HistorySegment]
    let now: Date

    var body: some View {
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        let span = dayEnd.timeIntervalSince(day)
        VStack(spacing: 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.06))
                    ForEach(segments) { seg in
                        let start = max(seg.start, day), end = min(seg.end, dayEnd)
                        if end > start {
                            Rectangle()
                                .fill(ActivityColor.color(for: seg.activity, in: model.state))
                                .frame(width: max(1, geo.size.width * end.timeIntervalSince(start) / span))
                                .offset(x: geo.size.width * start.timeIntervalSince(day) / span)
                                .help("\(seg.activity.name): \(seg.start.formatted(date: .omitted, time: .shortened)) – \(seg.end.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                    if now > day, now < dayEnd {
                        Rectangle()
                            .fill(Color.primary)
                            .frame(width: 2)
                            .offset(x: geo.size.width * now.timeIntervalSince(day) / span - 1)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 12)
            HStack {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(hourLabel(hour)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(byAdding: .hour, value: hour, to: day) ?? day
        return date.formatted(.dateTime.hour())
    }
}

/// Stable colours per activity, shared by the day bar and row stripes.
enum ActivityColor {
    private static let palette: [Color] = [
        Color(.sRGB, red: 0.36, green: 0.62, blue: 0.85),
        Color(.sRGB, red: 0.85, green: 0.65, blue: 0.30),
        Color(.sRGB, red: 0.55, green: 0.45, blue: 0.80),
        Color(.sRGB, red: 0.35, green: 0.70, blue: 0.62),
        Color(.sRGB, red: 0.82, green: 0.48, blue: 0.65),
        Color(.sRGB, red: 0.60, green: 0.70, blue: 0.35),
    ]

    static func color(for activity: Activity, in state: LedgerState) -> Color {
        switch activity.kind {
        case .countdown: return Color(.sRGB, red: 0.80, green: 0.36, blue: 0.32)
        case .none: return Color.gray.opacity(0.35)
        case .task:
            guard let i = state.tasks.firstIndex(where: { $0.id == activity.id }) else {
                return Color.gray.opacity(0.7)  // deleted task
            }
            return palette[i % palette.count]
        }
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

    private var isEditing: Bool { draftStart != nil || draftEnd != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(ActivityColor.color(for: segment.activity, in: model.state))
                    .frame(width: 5)
                    .frame(maxHeight: .infinity)
                timeEditor
                    // Rows whose pickers show dates take the room they need.
                    .frame(minWidth: HistoryColumns.time, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)

                ActivityPicker(
                    model: model,
                    selection: Binding(
                        get: { segment.activity.id },
                        set: { id in
                            guard id != segment.activity.id else { return }
                            model.setHistoryActivity(id, forSegmentStarting: segment.start)
                        }
                    ),
                    extra: model.state.activity(withID: segment.activity.id) == segment.activity
                        ? nil : segment.activity
                )
                .frame(minWidth: 140, maxWidth: .infinity)

                Text(DurationFormat.format(segment.duration))
                    .foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .trailing)
                Text(DurationFormat.signed(segment.delta))
                    .foregroundStyle(segment.delta < 0 ? .red : (segment.delta > 0 ? .green : .secondary))
                    .frame(width: 84, alignment: .trailing)
                Text(TimeFormat.format(balanceAfter))
                    .bold()
                    .frame(width: 84, alignment: .trailing)
            }
            .frame(minHeight: 26)
            if isEditing {
                preview
                    .font(.caption)
                    .padding(.leading, 15)
            }
        }
        .monospacedDigit()
        .padding(isEditing ? 4 : 0)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.accentColor, lineWidth: isEditing ? 1.5 : 0)
        )
        // Not `segment` itself: the running segment's end moves every tick.
        .onChange(of: segment.start) { cancel() }
        .onChange(of: segment.activity) { cancel() }
    }

    private var timeEditor: some View {
        HStack(spacing: 4) {
            timePicker(
                "Start",
                Binding(
                    get: { draftStart ?? segment.start },
                    set: {
                        draftStart = Self.minute($0) == Self.minute(segment.start) ? nil : Self.minute($0)
                    }),
                showDate: startShowsDate)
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
                    showDate: endShowsDate)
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

    private func timePicker(_ label: String, _ value: Binding<Date>, showDate: Bool) -> some View {
        DatePicker(
            label, selection: value,
            displayedComponents: showDate ? [.date, .hourAndMinute] : [.hourAndMinute]
        )
        .labelsHidden()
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
        return "The new times must overlap the current ones. To place it elsewhere, use \"I switched to\"."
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
    /// Colour of the segment the change was made in.
    let stripe: Color

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(stripe.opacity(0.5))
                .frame(width: 5)
                .frame(maxHeight: .infinity)
            HStack(spacing: 4) {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(.secondary)
                Text(adjustment.at, format: .dateTime.hour().minute())
            }
            .padding(.leading, 12)
            .frame(width: HistoryColumns.time, alignment: .leading)
            HStack(spacing: 6) {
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
            }
            .foregroundStyle(.secondary)
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 70)
            Text(DurationFormat.signed(adjustment.delta))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
            Text(TimeFormat.format(balanceAfter))
                .bold()
                .frame(width: 84, alignment: .trailing)
        }
        .monospacedDigit()
        .font(.callout)
        .frame(minHeight: 22)
    }
}

/// Picks from the existing activities. `extra` adds a snapshot no longer in the
/// task list (a deleted task) so a segment can keep showing it.
private struct ActivityPicker: View {
    let model: AppModel
    @Binding var selection: UUID
    let extra: Activity?

    var body: some View {
        Picker("Activity", selection: $selection) {
            ForEach(model.state.allActivities) { activity in
                Text(label(activity)).tag(activity.id)
            }
            if let extra {
                Divider()
                Text("\(extra.name) (deleted, \(RatioFormat.format(extra.ratio)))").tag(extra.id)
            }
        }
        .labelsHidden()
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

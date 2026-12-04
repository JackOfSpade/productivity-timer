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
                Button("Done", action: onDone)
            }
            HStack(spacing: 10) {
                Color.clear.frame(width: 5, height: 1)
                Text("Time").frame(width: 200, alignment: .leading)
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
        let first = model.state.historyStart
        let segments = model.state.timeline(at: now)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                ForEach(days()) { day in
                    Section {
                        VStack(spacing: 0) {
                            ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                                entryView(entry, first: first)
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
    private func entryView(_ entry: HistoryEntry, first: Date) -> some View {
        let stripe = ActivityColor.color(for: entry.segment.activity, in: model.state)
        return VStack(spacing: 2) {
            SegmentRow(
                model: model, segment: entry.segment, isOpen: entry.isOpen,
                isFirst: entry.segment.start == first, balanceAfter: entry.balanceAfter)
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
                .frame(width: 200 + 15, alignment: .leading)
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

private struct SegmentRow: View {
    let model: AppModel
    let segment: HistorySegment
    let isOpen: Bool
    let isFirst: Bool
    let balanceAfter: Double

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(ActivityColor.color(for: segment.activity, in: model.state))
                .frame(width: 5)
                .frame(maxHeight: .infinity)
            HStack(spacing: 4) {
                if isFirst {
                    Text(segment.start, format: .dateTime.hour().minute())
                        .help("Start of the editable history")
                } else {
                    DatePicker(
                        "Start",
                        selection: Binding(
                            get: { segment.start },
                            set: { model.moveHistorySegment(startingAt: segment.start, to: $0) }
                        ),
                        displayedComponents: [.hourAndMinute]
                    )
                    .labelsHidden()
                    .help("Move when this started")
                }
                Text("–")
                if isOpen {
                    Text("now").bold()
                } else if Calendar.current.isDate(segment.end, inSameDayAs: segment.start) {
                    Text(segment.end, format: .dateTime.hour().minute())
                } else {
                    Text(segment.end, format: .dateTime.weekday(.abbreviated).hour().minute())
                }
            }
            .frame(width: 200, alignment: .leading)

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
        .monospacedDigit()
        .frame(minHeight: 26)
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
            .frame(width: 200, alignment: .leading)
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

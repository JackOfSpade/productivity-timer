import SwiftUI
import TimerCore

/// Editable history of the free-time balance, opened from the header's history button.
struct HistorySheet: View {
    let model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
            InsertSwitchForm(model: model)
            Divider()
            // Re-render periodically so the running segment's duration stays current
            // even when the model clock is idle.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HistoryList(model: model, now: max(model.now, context.date))
            }
            if let err = model.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            Text("Changing history recalculates the balance. The last 14 days can be edited; deleted tasks keep their ratio until replaced.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(minWidth: 560, idealWidth: 600, minHeight: 420, idealHeight: 520)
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
                .frame(maxWidth: 200)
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

private struct HistoryList: View {
    let model: AppModel
    let now: Date

    var body: some View {
        let rows = Array(model.state.historyRows(at: now).reversed())
        let first = model.state.historyStart
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    switch row {
                    case .segment(let seg, let isOpen, let after):
                        SegmentRow(
                            model: model, segment: seg, isOpen: isOpen,
                            isFirst: seg.start == first, balanceAfter: after)
                    case .adjustment(let adj, let after):
                        AdjustmentRow(model: model, adjustment: adj, balanceAfter: after)
                    }
                }
            }
            .padding(.vertical, 2)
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
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if !Calendar.current.isDateInToday(segment.start) {
                    Text(segment.start, format: .dateTime.month(.abbreviated).day())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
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
                    } else {
                        Text(segment.end, format: .dateTime.hour().minute())
                    }
                }
                .monospacedDigit()
            }
            .frame(width: 170, alignment: .leading)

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
            .frame(maxWidth: .infinity)

            Text(DurationFormat.format(segment.duration))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
            Text(DurationFormat.signed(segment.delta))
                .foregroundStyle(segment.delta < 0 ? .red : (segment.delta > 0 ? .green : .secondary))
                .frame(width: 76, alignment: .trailing)
            Text(TimeFormat.format(balanceAfter))
                .bold()
                .frame(width: 76, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 2)
    }
}

private struct AdjustmentRow: View {
    let model: AppModel
    let adjustment: BalanceAdjustment
    let balanceAfter: Double

    var body: some View {
        HStack(spacing: 8) {
            Text(adjustment.at, format: .dateTime.hour().minute())
                .frame(width: 170, alignment: .leading)
            Label("Balance set manually", systemImage: "pencil")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.removeAdjustment(adjustment.id)
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this manual change")
            .accessibilityLabel("Remove manual balance change")
            Text(DurationFormat.signed(adjustment.delta))
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .trailing)
            Text(TimeFormat.format(balanceAfter))
                .bold()
                .frame(width: 76, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 2)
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

import SwiftUI
import TimerCore

/// Row under the tile grid showing the banked money; opens the bank popover.
struct BankBar: View {
    let model: AppModel
    var scale: Double = 1
    @State private var showing = false

    var body: some View {
        let s = scale
        Button {
            showing.toggle()
        } label: {
            HStack(spacing: 10 * s) {
                Image(systemName: "banknote.fill")
                    .font(.system(size: 16 * s, weight: .semibold))
                    .foregroundStyle(Color.dollarGreen)
                    .frame(width: 32 * s, height: 32 * s)
                    .background(Circle().fill(Color.dollarGreen.opacity(0.18)))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Bank")
                        .font(.system(size: 10 * s, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(MoneyFormat.format(model.bankedDollars))
                        .font(.system(size: 18 * s, weight: .bold))
                        .foregroundStyle(Color.dollarGreen)
                        .monospacedDigit()
                }
                Text("\(DurationFormat.format(model.state.bankedSeconds)) banked")
                    .font(.system(size: 14 * s))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .padding(.leading, 4 * s)
                if model.wageNeedsReview {
                    Label("Wage update due", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 11 * s))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11 * s, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, 4 * s)
            .padding(.trailing, 14 * s)
            .frame(height: 40 * s)
            .background(RoundedRectangle(cornerRadius: 10 * s).fill(Color.primary.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 10 * s).strokeBorder(Color.primary.opacity(0.16)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Bank free time as money, spend it, or turn it back into free time")
        .popover(isPresented: $showing, arrowEdge: .top) {
            BankPopover(model: model)
        }
    }
}

private enum BankTab: String, CaseIterable, Identifiable {
    case bank = "Bank time", spend = "Spend", withdraw = "Withdraw"
    var id: Self { self }
}

struct BankPopover: View {
    let model: AppModel
    @State private var tab = BankTab.bank
    @State private var amount = ""
    @State private var note = ""
    @State private var error: String?
    @Environment(\.uiScale) private var s

    private var wage: WageRate { model.wage }

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * s) {
            VStack(alignment: .leading, spacing: 2 * s) {
                Text(MoneyFormat.format(model.bankedDollars))
                    .font(.system(size: 28 * s, weight: .bold))
                    .foregroundStyle(Color.dollarGreen)
                    .monospacedDigit()
                Text("\(DurationFormat.format(model.state.bankedSeconds)) of free time banked at \(MoneyFormat.format(wage.hourly))/hr")
                    .font(.system(size: 13 * s))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ScaledSegmentedPicker(
                options: BankTab.allCases, selection: $tab, title: \.rawValue, scale: s)
            .onChange(of: tab) {
                amount = ""
                note = ""
                error = nil
            }

            form
                .onChange(of: amount) { error = nil }
                .onChange(of: note) { error = nil }

            if let error {
                Text(error).font(.system(size: 11 * s)).foregroundStyle(.red)
            }

            Divider()
            BankLogList(log: model.state.bankLog, scale: s)
            Divider()
            footer
        }
        .padding(14 * s)
        .frame(width: 380 * s)
    }

    @ViewBuilder
    private var form: some View {
        switch tab {
        case .bank:
            let available = max(0, model.balance)
            HStack(spacing: 6 * s) {
                TextField("Time", text: $amount, prompt: Text("30 (minutes) or 1:30:00"))
                    .onSubmit { submit(all: false) }
                    .modifier(field)
                    .help("H:MM:SS, M:SS, or minutes")
                Button("All") { submit(all: true) }
                    .buttonStyle(ScaledButtonStyle(scale: s))
                    .disabled(available <= 0)
                    .help("Bank all \(TimeFormat.format(available)) of free time")
                Button("Bank") { submit(all: false) }
                    .buttonStyle(ScaledButtonStyle(prominent: true, scale: s))
                    .keyboardShortcut(.defaultAction)
                    .disabled(bankPreviewSeconds == nil)
            }
            Text(bankPreview(available: available))
                .font(.system(size: 11 * s)).foregroundStyle(.secondary).monospacedDigit()
        case .spend:
            TextField("What for?", text: $note, prompt: Text("Headphones"))
                .onSubmit { submit(all: false) }
                .modifier(field)
            HStack(spacing: 6 * s) {
                TextField("Amount", text: $amount, prompt: Text("$25.00"))
                    .onSubmit { submit(all: false) }
                    .modifier(field)
                Button("Spend") { submit(all: false) }
                    .buttonStyle(ScaledButtonStyle(prominent: true, scale: s))
                    .keyboardShortcut(.defaultAction)
                    .disabled(MoneyFormat.parse(amount) == nil)
            }
            Text(dollarPreview(prefix: "Uses", unit: "banked time"))
                .font(.system(size: 11 * s)).foregroundStyle(.secondary).monospacedDigit()
        case .withdraw:
            HStack(spacing: 6 * s) {
                TextField("Amount", text: $amount, prompt: Text("$10.00"))
                    .onSubmit { submit(all: false) }
                    .modifier(field)
                Button("All") { submit(all: true) }
                    .buttonStyle(ScaledButtonStyle(scale: s))
                    .disabled(model.state.bankedSeconds <= 0)
                    .help("Turn the whole bank back into free time")
                Button("Withdraw") { submit(all: false) }
                    .buttonStyle(ScaledButtonStyle(prominent: true, scale: s))
                    .keyboardShortcut(.defaultAction)
                    .disabled(MoneyFormat.parse(amount) == nil)
            }
            Text(dollarPreview(prefix: "Adds back", unit: "free time"))
                .font(.system(size: 11 * s)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var field: InputFieldChrome { InputFieldChrome(scale: s, height: 28) }

    private var bankPreviewSeconds: Double? {
        TimeFormat.parse(amount).flatMap { $0 > 0 ? $0 : nil }
    }

    private func bankPreview(available: Double) -> String {
        let free = "Free time available: \(TimeFormat.format(available))"
        guard let s = bankPreviewSeconds else { return free }
        if s > available + 1 { return "More than your \(TimeFormat.format(available)) of free time" }
        return "\(DurationFormat.format(s)) → \(MoneyFormat.format(wage.dollars(forSeconds: s))) · \(free)"
    }

    private func dollarPreview(prefix: String, unit: String) -> String {
        let held = MoneyFormat.format(model.bankedDollars)
        guard let d = MoneyFormat.parse(amount), d > 0 else { return "\(held) available" }
        if d > model.bankedDollars + 0.005 { return "More than the \(held) in the bank" }
        return "\(prefix) \(DurationFormat.format(wage.seconds(forDollars: d))) of \(unit)"
    }

    private func submit(all: Bool) {
        let text: String? = all ? nil : amount
        if !all, amount.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let result: String?
        switch tab {
        case .bank: result = model.bankTime(text: text)
        case .spend: result = model.spend(text: amount, note: note)
        case .withdraw: result = model.withdraw(text: text)
        }
        if let result {
            error = result
        } else {
            error = nil
            amount = ""
            note = ""
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4 * s) {
            Text("\(wage.source), checked \(wage.asOf.formatted(date: .abbreviated, time: .omitted)).")
            if model.wageNeedsReview {
                Label {
                    Text("Minimum wages changed on \(wage.nextChange.formatted(date: .abbreviated, time: .omitted)). Ask Claude Code to update `WageRate.current` with the new average.")
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill")
                }
                .foregroundStyle(.orange)
            } else {
                Text("Update reminder from \(wage.reviewDue.formatted(date: .abbreviated, time: .omitted)).")
            }
        }
        .font(.system(size: 10 * s))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BankLogList: View {
    let log: [BankTransaction]
    let scale: Double

    var body: some View {
        if log.isEmpty {
            Text("No transactions yet.")
                .font(.system(size: 12 * scale))
                .foregroundStyle(.secondary)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6 * scale) {
                    ForEach(log.reversed()) { row($0) }
                }
            }
            .frame(maxHeight: 180 * scale)
        }
    }

    private func row(_ t: BankTransaction) -> some View {
        let s = scale
        return HStack(spacing: 8 * s) {
            Image(systemName: icon(t.kind))
                .foregroundStyle(.secondary)
                .frame(width: 16 * s)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(t)).lineLimit(1)
                Text("\(t.at.formatted(date: .abbreviated, time: .shortened)) · \(MoneyFormat.format(t.hourlyRate))/hr")
                    .font(.system(size: 10 * s))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text((t.kind == .deposit ? "+" : "−") + MoneyFormat.format(t.dollars))
                Text(DurationFormat.format(t.seconds))
                    .font(.system(size: 10 * s))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .font(.system(size: 12 * s))
    }

    private func icon(_ kind: BankTransaction.Kind) -> String {
        switch kind {
        case .deposit: return "arrow.down.to.line"
        case .spend: return "cart"
        case .withdrawal: return "arrow.up.to.line"
        }
    }

    private func title(_ t: BankTransaction) -> String {
        switch t.kind {
        case .deposit: return "Banked free time"
        case .spend: return t.note.isEmpty ? "Spent" : t.note
        case .withdrawal: return "Back to free time"
        }
    }
}

extension Color {
    /// "Dollar bill" green (#85BB65), the common reference for the green ink on US notes.
    static let dollarGreen = Color(.sRGB, red: 133 / 255, green: 187 / 255, blue: 101 / 255)
}

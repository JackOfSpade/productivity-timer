import SwiftUI
import TimerCore

struct ContentView: View {
    let model: AppModel
    @State private var showingBalanceSheet = false

    var body: some View {
        VStack(spacing: 12) {
            header
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.state.tasks) { task in
                        TaskRow(model: model, activity: task, deletable: true)
                    }
                }
            }
            AddTaskForm(model: model)
            TaskRow(model: model, activity: .none, deletable: false)
            if let err = model.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
        }
        .padding()
        .frame(minWidth: 360, minHeight: 420)
        .sheet(isPresented: $showingBalanceSheet) {
            BalanceSheet(model: model, isPresented: $showingBalanceSheet)
        }
    }

    private var header: some View {
        let isActive = model.state.active.kind == .countdown
        return HStack(spacing: 8) {
            Button(action: model.toggleCountdown) {
                VStack(spacing: 4) {
                    Text("Free time").font(.headline)
                    BalanceText(model: model)
                        .font(.system(size: 56, weight: .bold))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(ActivityButtonStyle(isActive: isActive, cornerRadius: 16))
            .accessibilityValue(isActive ? "active" : "inactive")

            Button {
                showingBalanceSheet = true
            } label: {
                Image(systemName: "pencil")
            }
            .help("Set balance")
            .accessibilityLabel("Set balance")
        }
    }
}

/// The only view that reads `model.now`, so per-tick updates re-render just this text.
struct BalanceText: View {
    let model: AppModel
    var prefix = ""

    var body: some View {
        Text(prefix + TimeFormat.format(model.balance))
            .monospacedDigit()
    }
}

/// Green when active, red otherwise; used for the countdown header and task rows.
struct ActivityButtonStyle: ButtonStyle {
    let isActive: Bool
    var cornerRadius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        configuration.label
            .foregroundStyle(.white)
            .background(shape.fill(isActive ? Color.green : Color.red))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct AddTaskForm: View {
    let model: AppModel
    @State private var name = ""
    @State private var ratio = ""
    @State private var error: String?

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && RatioFormat.parse(ratio) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Task name", text: $name)
                    .onSubmit(add)
                TextField("Ratio (free min per min)", text: $ratio, prompt: Text("0.5"))
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(!canAdd)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func add() {
        guard canAdd else { return }
        if let err = model.addTask(name: name, ratioText: ratio) {
            error = err
        } else {
            name = ""
            ratio = ""
            error = nil
        }
    }
}

struct TaskRow: View {
    let model: AppModel
    let activity: Activity
    let deletable: Bool
    @State private var confirmDelete = false

    var body: some View {
        let isActive = model.state.activeID == activity.id
        HStack(spacing: 8) {
            Button {
                model.select(id: activity.id)
            } label: {
                HStack {
                    Text(activity.name)
                    Spacer()
                    Text(RatioFormat.format(activity.ratio)).monospacedDigit()
                    if isActive {
                        Image(systemName: "play.fill")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(ActivityButtonStyle(isActive: isActive))
            .accessibilityValue(isActive ? "active" : "inactive")

            if deletable {
                Button {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete \(activity.name)")
                .confirmationDialog("Delete \(activity.name)?", isPresented: $confirmDelete) {
                    Button("Delete", role: .destructive) {
                        model.deleteTask(id: activity.id)
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }
}

struct BalanceSheet: View {
    let model: AppModel
    @Binding var isPresented: Bool
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set free time balance").font(.headline)
            TextField("Balance", text: $text)
                .onSubmit(save)
            Text("Format: H:MM:SS, M:SS, or minutes. Prefix - for negative.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 340)
        .onAppear { text = TimeFormat.format(model.balance) }
    }

    private func save() {
        // Return can fire both onSubmit and the default button; save only once.
        guard isPresented else { return }
        if let err = model.setBalance(text: text) {
            error = err
        } else {
            isPresented = false
        }
    }
}

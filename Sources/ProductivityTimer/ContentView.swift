import SwiftUI
import TimerCore

struct ContentView: View {
    let model: AppModel
    @State private var showingBalanceSheet = false

    var body: some View {
        VStack(spacing: 12) {
            header
            TaskGrid(model: model)
            AddTaskForm(model: model)
            TaskRow(model: model, activity: .none)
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

fileprivate extension Color {
    /// Muted (desaturated) to reduce eye strain while keeping ~4.9:1 contrast with white text.
    static let activeGreen = Color(.sRGB, red: 63 / 255, green: 125 / 255, blue: 82 / 255)
    static let inactiveRed = Color(.sRGB, red: 181 / 255, green: 82 / 255, blue: 74 / 255)
}

/// Muted green when active, muted red otherwise; used for the countdown header and task rows.
struct ActivityButtonStyle: ButtonStyle {
    let isActive: Bool
    var cornerRadius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        configuration.label
            .foregroundStyle(.white)
            .background(shape.fill(isActive ? Color.activeGreen : Color.inactiveRed))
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

struct TaskGrid: View {
    let model: AppModel
    private let spacing: Double = 8
    private let minSide: Double = 72

    var body: some View {
        GeometryReader { geo in
            let tasks = model.state.tasks
            let fit = GridFit.bestFit(count: tasks.count, width: geo.size.width, height: geo.size.height, spacing: spacing)
            if tasks.isEmpty {
                Text("No tasks")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if fit.side >= minSide {
                grid(tasks, columns: fit.columns, side: fit.side)
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                let columns = max(1, Int((geo.size.width + spacing) / (minSide + spacing)))
                ScrollView {
                    grid(tasks, columns: columns, side: minSide)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func grid(_ tasks: [Activity], columns: Int, side: Double) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(side), spacing: spacing), count: columns),
            spacing: spacing
        ) {
            ForEach(tasks) { task in
                TaskTile(model: model, activity: task)
                    .frame(width: side, height: side)
            }
        }
    }
}

struct TaskTile: View {
    let model: AppModel
    let activity: Activity
    @State private var confirmDelete = false

    var body: some View {
        let isActive = model.state.activeID == activity.id
        Button {
            model.select(id: activity.id)
        } label: {
            VStack(spacing: 4) {
                Text(activity.name)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                Text(RatioFormat.format(activity.ratio))
                    .font(.subheadline)
                    .monospacedDigit()
                if isActive {
                    Image(systemName: "play.fill")
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ActivityButtonStyle(isActive: isActive, cornerRadius: 14))
        .accessibilityValue(isActive ? "active" : "inactive")
        .overlay(alignment: .topTrailing) {
            Button {
                confirmDelete = true
            } label: {
                Image(systemName: "trash").foregroundStyle(.white.opacity(0.85))
            }
            .buttonStyle(.plain)
            .padding(6)
            .accessibilityLabel("Delete \(activity.name)")
        }
        .contextMenu {
            Button("Delete", role: .destructive) { confirmDelete = true }
        }
        .confirmationDialog("Delete \(activity.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                model.deleteTask(id: activity.id)
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct TaskRow: View {
    let model: AppModel
    let activity: Activity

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

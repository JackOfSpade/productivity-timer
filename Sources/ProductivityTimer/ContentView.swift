import AppKit
import SwiftUI
import TimerCore

struct ContentView: View {
    let model: AppModel
    @State private var showingHistory = false
    @State private var editingBalance = false
    @State private var balanceText = ""
    @State private var balanceError: String?
    @FocusState private var balanceFieldFocused: Bool
    @State private var pendingDelete: Activity?
    @State private var windowSize = CGSize(width: 800, height: 600)

    /// Footer size relative to its smallest design, following the window like the tiles do.
    private var footerScale: Double {
        let s = min(windowSize.width / 1000, windowSize.height / 700)
        return min(max(s, 1), 2.5)
    }

    /// One row fits once the window is wider than the bank pill plus the add-task row.
    private var footerIsWide: Bool { windowSize.width >= 900 * footerScale }

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                content(width: geo.size.width, height: geo.size.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One compact row when there is room, stacked otherwise. AnyLayout keeps the
            // views' identity, so text typed in the add-task fields survives a resize.
            let layout = footerIsWide
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            layout {
                BankBar(model: model, scale: footerScale)
                    .fixedSize()
                if footerIsWide { Spacer(minLength: 0) }
                if !showingHistory {
                    AddTaskForm(model: model, scale: footerScale)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let err = balanceError ?? model.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
        }
        .padding()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        // History rows need more width than the tile grid.
        .frame(minWidth: showingHistory ? 760 : 360, minHeight: 420)
        .confirmationDialog(
            pendingDelete.map { "Delete \($0.name)?" } ?? "Delete task?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { task in
            Button("Delete", role: .destructive) {
                model.deleteTask(id: task.id)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }

    private static let spacing: Double = 8
    private static let minSide: Double = 72
    private static let minFont: Double = 10
    private static let bannerVPad: Double = 12
    private static let bannerLineSpacing: Double = 4
    private static let pencilWidth: Double = 44
    private static let bannerHPad: Double = 12
    private static let worstTimer = "-88:88:88"

    private func bannerHeight(_ s: Double) -> Double {
        TextMeasure.lineHeight(size: s, monospacedDigits: false) * 2
            + Self.bannerLineSpacing + 2 * Self.bannerVPad
    }

    private func tileInset(_ side: Double) -> Double { max(12, side * 0.1) }

    private func bannerFits(_ s: Double, width: Double) -> Bool {
        let avail = width - Self.spacing - Self.pencilWidth - 2 * Self.bannerHPad
        guard avail > 0 else { return false }
        return TextMeasure.width("Free time", size: s, monospacedDigits: false) <= avail
            && TextMeasure.width(Self.worstTimer, size: s, monospacedDigits: true) <= avail
    }

    private func tilesFit(_ s: Double, names: [String], ratios: [String], side: Double) -> Bool {
        let inset = tileInset(side)
        let innerW = side - 2 * inset
        let innerH = side - 2 * inset
        guard innerW > 0, innerH > 0 else { return false }
        let ratioSize = s * 0.6
        let ratioH = TextMeasure.lineHeight(size: ratioSize, monospacedDigits: true)
        for (name, ratio) in zip(names, ratios) {
            if TextMeasure.widestWord(name, size: s) > innerW { return false }
            let nameH = TextMeasure.wrappedHeight(name, size: s, width: innerW)
            if nameH + 4 + ratioH > innerH { return false }
            // Ratio text plus the inline play icon (worst case).
            let ratioW = TextMeasure.width(ratio, size: ratioSize, monospacedDigits: true) + ratioSize * 1.2 + 4
            if ratioW > innerW { return false }
        }
        return true
    }

    private func layoutFits(_ s: Double, width: Double, height: Double, tiles: [Activity]) -> Bool {
        guard bannerFits(s, width: width) else { return false }
        let gridH = height - bannerHeight(s) - 12
        let fit = GridFit.bestFit(count: tiles.count, width: width, height: gridH, spacing: Self.spacing)
        guard fit.side > 0 else { return false }
        return tilesFit(
            s,
            names: tiles.map(\.name),
            ratios: tiles.map { RatioFormat.format($0.ratio) },
            side: fit.side
        )
    }

    /// Height of the add-task form plus spacing; reserved while history hides the form
    /// so the banner keeps its size.
    private static let formReserve: Double = 34

    @ViewBuilder
    private func content(width: Double, height: Double) -> some View {
        let tiles = model.state.tasks + [Activity.none]
        let fitHeight = showingHistory ? height - Self.formReserve : height
        let found = FontFit.largest(min: Self.minFont, max: 400) { s in
            layoutFits(s, width: width, height: fitHeight, tiles: tiles)
        }
        let allFit = layoutFits(found, width: width, height: fitHeight, tiles: tiles)
        let s = allFit ? found : Self.minFont
        let gridH = max(0, height - bannerHeight(s) - 12)
        let fit = GridFit.bestFit(count: tiles.count, width: width, height: gridH, spacing: Self.spacing)
        VStack(spacing: 12) {
            header(fontSize: s)
            if showingHistory {
                HistoryPanel(model: model) { showingHistory = false }
                    .frame(width: width, height: gridH)
            } else if fit.side >= Self.minSide {
                TaskGridView(
                    model: model,
                    columns: fit.columns,
                    side: fit.side,
                    fontSize: s,
                    onDelete: { pendingDelete = $0 }
                )
                    .frame(width: width, height: gridH)
            } else {
                let columns = max(1, Int((width + Self.spacing) / (Self.minSide + Self.spacing)))
                ScrollView {
                    TaskGridView(
                        model: model,
                        columns: columns,
                        side: Self.minSide,
                        fontSize: s,
                        onDelete: { pendingDelete = $0 }
                    )
                        .frame(maxWidth: .infinity)
                }
                .frame(width: width, height: gridH)
            }
        }
    }
}

private struct TaskGridView: View {
    let model: AppModel
    let columns: Int
    let side: Double
    let fontSize: Double
    let onDelete: (Activity) -> Void
    @State private var reorder = TileReorder()

    private static let spacing: Double = 8
    private static let gridSpace = "taskGrid"

    var body: some View {
        tileGrid(reorder.ordered(model.state.tasks) + [Activity.none])
    }

    private func tileGrid(_ tiles: [Activity]) -> some View {
        ZStack(alignment: .topLeading) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(side), spacing: Self.spacing), count: columns),
                spacing: Self.spacing
            ) {
                ForEach(tiles) { tile in
                    let taskTile = TaskTile(
                        model: model,
                        activity: tile,
                        fontSize: fontSize,
                        inset: max(12, side * 0.1),
                        isSelectionSuppressed: reorder.suppressesSelection(of: tile.id),
                        onDelete: { onDelete(tile) }
                    )
                        .frame(width: side, height: side)
                    if tile.id == Activity.noneID {
                        taskTile
                    } else {
                        taskTile
                            .opacity(reorder.draggedID == tile.id ? 0.12 : 1)
                            .reportsTileFrame(tile.id, in: Self.gridSpace)
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.gridSpace))
                                    .onChanged { value in
                                        updateTaskDrag(tile.id, at: value.location)
                                    }
                                    .onEnded { _ in finishTaskDrag() }
                            )
                    }
                }
            }

            if let draggedTaskID = reorder.draggedID,
               let draggedTask = model.state.tasks.first(where: { $0.id == draggedTaskID }) {
                TaskTile(
                    model: model,
                    activity: draggedTask,
                    fontSize: fontSize,
                    inset: max(12, side * 0.1),
                    isSelectionSuppressed: true,
                    onDelete: {}
                )
                .frame(width: side, height: side)
                .position(reorder.liftedCenter(side: side))
                .scaleEffect(1.04)
                .rotationEffect(.degrees(1.5))
                .shadow(color: .black.opacity(0.3), radius: 12, x: 0, y: 6)
                .allowsHitTesting(false)
                .zIndex(2)
            }
        }
        .coordinateSpace(name: Self.gridSpace)
        .onPreferenceChange(TileFramePreferenceKey.self) { reorder.frames = $0 }
    }

    private func updateTaskDrag(_ taskID: UUID, at location: CGPoint) {
        guard let order = reorder.drag(taskID, to: location, tasks: model.state.tasks) else { return }
        withAnimation(.snappy(duration: 0.18)) {
            reorder.order = order
        }
    }

    private func finishTaskDrag() {
        if let order = reorder.drop() {
            model.reorderTasks(ids: order)
        }
        let finishedTaskID = reorder.recentID
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            reorder.clearRecent(finishedTaskID)
        }
    }
}

extension ContentView {
    private func header(fontSize s: Double) -> some View {
        let isActive = model.state.active.kind == .countdown
        return HStack(spacing: 8) {
            if editingBalance {
                balanceEditor(fontSize: s, isActive: isActive)
            } else {
                Button(action: model.toggleCountdown) {
                    VStack(spacing: Self.bannerLineSpacing) {
                        Text("Free time")
                            .font(.system(size: s, weight: .bold))
                            .lineLimit(1)
                        BalanceText(model: model)
                            .font(.system(size: s, weight: .bold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(ActivityButtonStyle(isActive: isActive, cornerRadius: 16))
                .accessibilityValue(isActive ? "active" : "inactive")
            }

            VStack(spacing: 6) {
                if editingBalance {
                    Button(action: saveBalance) {
                        Image(systemName: "checkmark")
                    }
                    .help("Save balance (Return)")
                    .accessibilityLabel("Save balance")
                    Button(action: cancelBalanceEdit) {
                        Image(systemName: "xmark")
                    }
                    .help("Cancel (Esc)")
                    .accessibilityLabel("Cancel balance edit")
                } else {
                    Button(action: startBalanceEdit) {
                        Image(systemName: "pencil")
                    }
                    .help("Edit balance")
                    .accessibilityLabel("Edit balance")
                    Button {
                        showingHistory.toggle()
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(showingHistory ? Color.accentColor : Color.primary)
                    }
                    .help(showingHistory ? "Close history" : "History")
                    .accessibilityLabel(showingHistory ? "Close history" : "History")
                }
            }
            .frame(width: Self.pencilWidth)
        }
        .frame(height: bannerHeight(s))
    }

    /// The banner with its timer turned into a text field.
    private func balanceEditor(fontSize s: Double, isActive: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return VStack(spacing: Self.bannerLineSpacing) {
            Text("Free time")
                .font(.system(size: s, weight: .bold))
                .lineLimit(1)
            TextField("H:MM:SS", text: $balanceText)
                .textFieldStyle(.plain)
                .font(.system(size: s, weight: .bold))
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .focused($balanceFieldFocused)
                // Focus once the field is in the window.
                .onAppear { DispatchQueue.main.async { balanceFieldFocused = true } }
                .onSubmit(saveBalance)
                .onExitCommand(perform: cancelBalanceEdit)
                .onChange(of: balanceText) { balanceError = nil }
                .accessibilityLabel("Balance")
                .help("H:MM:SS, M:SS, or minutes. Prefix - for negative.")
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(isActive ? Color.activeGreen : Color.inactiveRed))
        .overlay(shape.strokeBorder(.white.opacity(0.9), lineWidth: 3))
    }

    private func startBalanceEdit() {
        balanceText = TimeFormat.format(model.balance)
        balanceError = nil
        editingBalance = true
        balanceFieldFocused = true
    }

    private func saveBalance() {
        guard editingBalance else { return }
        if let err = model.setBalance(text: balanceText) {
            balanceError = err
            balanceFieldFocused = true
        } else {
            editingBalance = false
            balanceError = nil
        }
    }

    private func cancelBalanceEdit() {
        editingBalance = false
        balanceError = nil
    }
}

/// AppKit text measurement used to pick the shared font size.
enum TextMeasure {
    private static func font(_ size: Double, monospacedDigits: Bool) -> NSFont {
        monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
            : NSFont.systemFont(ofSize: size, weight: .bold)
    }

    private static func bounds(_ text: String, size: Double, monospacedDigits: Bool, width: Double) -> CGSize {
        let str = NSAttributedString(
            string: text,
            attributes: [.font: font(size, monospacedDigits: monospacedDigits)]
        )
        let rect = str.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    static func lineHeight(size: Double, monospacedDigits: Bool) -> Double {
        bounds("Ag8", size: size, monospacedDigits: monospacedDigits, width: .greatestFiniteMagnitude).height
    }

    static func width(_ text: String, size: Double, monospacedDigits: Bool) -> Double {
        bounds(text, size: size, monospacedDigits: monospacedDigits, width: .greatestFiniteMagnitude).width
    }

    static func widestWord(_ text: String, size: Double) -> Double {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { width(String($0), size: size, monospacedDigits: false) }
            .max() ?? 0
    }

    static func wrappedHeight(_ text: String, size: Double, width: Double) -> Double {
        bounds(text, size: size, monospacedDigits: false, width: width).height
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
    var scale: Double = 1
    @State private var name = ""
    @State private var ratio = ""
    @State private var error: String?

    private var canAdd: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && RatioFormat.parse(ratio) != nil
    }

    var body: some View {
        let s = scale
        VStack(alignment: .leading, spacing: 6 * s) {
            HStack(spacing: 8 * s) {
                TextField("Task name", text: $name, prompt: Text("New task name"))
                    .onSubmit(add)
                    .textFieldStyle(.plain)
                    .modifier(InputFieldChrome(icon: "plus.circle", scale: s))
                    .frame(minWidth: 90, maxWidth: 280 * s)
                TextField("Ratio (free min per min)", text: $ratio, prompt: Text("0.5"))
                    .onSubmit(add)
                    .textFieldStyle(.plain)
                    .monospacedDigit()
                    .modifier(InputFieldChrome(icon: "hourglass", suffix: "free min / min", scale: s))
                    .frame(minWidth: 130, maxWidth: 210 * s)
                    .help("Free minutes earned per minute of this task")
                Button(action: add) {
                    Label("Add", systemImage: "plus")
                        .font(.system(size: 15 * s, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14 * s)
                        .frame(height: 40 * s)
                        .background(RoundedRectangle(cornerRadius: 10 * s).fill(Color.accentColor))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(canAdd ? 1 : 0.4)
                .disabled(!canAdd)
            }
            if let error {
                Text(error).font(.system(size: 11 * s)).foregroundStyle(.red)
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

/// Rounded, visible input chrome so the add-task fields stand out on the dark window.
private struct InputFieldChrome: ViewModifier {
    let icon: String
    var suffix: String? = nil
    var scale: Double = 1

    func body(content: Content) -> some View {
        let s = scale
        HStack(spacing: 6 * s) {
            Image(systemName: icon)
                .font(.system(size: 14 * s))
                .foregroundStyle(.secondary)
            content
                .font(.system(size: 16 * s))
            if let suffix {
                Text(suffix)
                    .font(.system(size: 12 * s))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10 * s)
        .frame(height: 40 * s)
        .background(RoundedRectangle(cornerRadius: 10 * s).fill(Color.primary.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 10 * s).strokeBorder(Color.primary.opacity(0.18)))
    }
}

/// Popover form for editing a task's name and ratio.
struct TaskEditForm: View {
    let model: AppModel
    let activity: Activity
    let onClose: () -> Void
    @State private var name: String
    @State private var ratio: String
    @State private var error: String?

    init(model: AppModel, activity: Activity, onClose: @escaping () -> Void) {
        self.model = model
        self.activity = activity
        self.onClose = onClose
        _name = State(initialValue: activity.name)
        _ratio = State(initialValue: RatioFormat.formatValue(activity.ratio))
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && RatioFormat.parse(ratio) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Task name", text: $name)
                .onSubmit(save)
            TextField("Ratio (free min per min)", text: $ratio)
                .onSubmit(save)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onClose)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(12)
        .frame(width: 280)
    }

    private func save() {
        guard canSave else { return }
        if let err = model.editTask(id: activity.id, name: name, ratioText: ratio) {
            error = err
        } else {
            error = nil
            onClose()
        }
    }
}

struct TaskTile: View {
    let model: AppModel
    let activity: Activity
    let fontSize: Double
    let inset: Double
    let isSelectionSuppressed: Bool
    let onDelete: () -> Void
    @State private var isEditing = false

    private var isDeletable: Bool { activity.id != Activity.none.id }

    var body: some View {
        let isActive = model.state.activeID == activity.id
        let tile = Button {
            if !isSelectionSuppressed {
                model.select(id: activity.id)
            }
        } label: {
            VStack(spacing: 4) {
                Text(activity.name)
                    .font(.system(size: fontSize, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(RatioFormat.format(activity.ratio))
                        .font(.system(size: fontSize * 0.6))
                        .monospacedDigit()
                        .lineLimit(1)
                    if isActive {
                        Image(systemName: "play.fill")
                            .font(.system(size: fontSize * 0.6))
                    }
                }
            }
            .padding(inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ActivityButtonStyle(isActive: isActive, cornerRadius: 14))
        .accessibilityValue(isActive ? "active" : "inactive")

        if isDeletable {
            ZStack(alignment: .topTrailing) {
                tile
                Button {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .zIndex(1)
                .accessibilityLabel("Delete \(activity.name)")
                .help("Delete \(activity.name)")
                Button {
                    isEditing = true
                } label: {
                    Image(systemName: "pencil")
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .padding(.trailing, 28)
                .zIndex(1)
                .accessibilityLabel("Edit \(activity.name)")
                .help("Edit \(activity.name)")
            }
                .popover(isPresented: $isEditing, arrowEdge: .bottom) {
                    TaskEditForm(model: model, activity: activity) { isEditing = false }
                }
                .contextMenu {
                    Button("Edit…") { isEditing = true }
                    Button("Delete", role: .destructive) { onDelete() }
                }
        } else {
            tile
        }
    }
}

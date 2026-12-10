import AppKit
import Observation
import SwiftUI
import TimerCore

/// Borderless floating panel that never takes keyboard focus from the app in front.
final class MiniPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Delivers the first click to the tiles even though the panel is never key, and
/// reports hover itself: SwiftUI's `onHover` stays silent in a window that is never key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        hoverArea = area
        syncHover()
    }

    /// No enter or exit event arrives when the panel appears, moves or resizes under a
    /// resting pointer, so the pointer is checked directly.
    func syncHover() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        onHover?(bounds.contains(point))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === hoverArea { onHover?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === hoverArea { onHover?(false) }
    }
}

/// Owns the always-on-top mini panel: visibility, click-through and placement.
@MainActor
@Observable
final class MiniPanelController {
    static let shared = MiniPanelController()

    private(set) var isVisible: Bool
    private(set) var clickThrough: Bool
    private(set) var hovering = false

    @ObservationIgnored private var panel: MiniPanel?
    @ObservationIgnored private var host: FirstMouseHostingView<MiniPanelView>?
    @ObservationIgnored private var size = CGSize.zero
    /// Mouse and panel positions when a drag began, in screen coordinates.
    @ObservationIgnored private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private static let visibleKey = "miniPanel.visible"
    private static let clickThroughKey = "miniPanel.clickThrough"
    private static let anchorXKey = "miniPanel.anchorX"
    private static let anchorYKey = "miniPanel.anchorY"
    /// Gap between the panel and the screen's top-right corner by default.
    private static let margin: Double = 8

    private init() {
        isVisible = defaults.object(forKey: Self.visibleKey) as? Bool ?? true
        clickThrough = defaults.bool(forKey: Self.clickThroughKey)
    }

    func start(model: AppModel) {
        guard panel == nil else { return }
        let panel = MiniPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = clickThrough

        let host = FirstMouseHostingView(rootView: MiniPanelView(model: model, controller: self))
        host.onHover = { [weak self] inside in
            guard let self, self.hovering != inside else { return }
            self.hovering = inside
        }
        self.host = host
        panel.contentView = host
        self.panel = panel
        size = host.fittingSize
        place()
        if isVisible { panel.orderFrontRegardless() }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        AppLogger.shared.info(
            "mini panel started: visible=\(isVisible) clickThrough=\(clickThrough)", category: "app")
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        defaults.set(visible, forKey: Self.visibleKey)
        if visible {
            place()
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }

    func setClickThrough(_ on: Bool) {
        clickThrough = on
        defaults.set(on, forKey: Self.clickThroughKey)
        panel?.ignoresMouseEvents = on
        // No exit event arrives once the panel ignores the mouse.
        if on { hovering = false } else { host?.syncHover() }
    }

    /// Forgets a dragged position and returns to the top-right corner.
    func resetPosition() {
        defaults.removeObject(forKey: Self.anchorXKey)
        defaults.removeObject(forKey: Self.anchorYKey)
        place()
    }

    /// Called by the SwiftUI content when tasks are added, removed or renamed.
    func contentSizeChanged(_ newSize: CGSize) {
        guard newSize != size, newSize.width > 0, newSize.height > 0 else { return }
        size = newSize
        place()
    }

    // MARK: Placement

    /// The panel is pinned by its top-right corner so it grows left and down.
    private var savedAnchor: NSPoint? {
        guard let x = defaults.object(forKey: Self.anchorXKey) as? Double,
            let y = defaults.object(forKey: Self.anchorYKey) as? Double
        else { return nil }
        return NSPoint(x: x, y: y)
    }

    private func anchor() -> NSPoint {
        // A saved spot is only used while some screen still contains it.
        if let saved = savedAnchor,
            NSScreen.screens.contains(where: {
                $0.frame.contains(NSPoint(x: saved.x - 20, y: saved.y - 20))
            })
        {
            return saved
        }
        let frame = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? .zero
        return NSPoint(x: frame.maxX - Self.margin, y: frame.maxY - Self.margin)
    }

    private func place() {
        guard let panel, dragStart == nil else { return }
        let corner = anchor()
        panel.setFrame(
            NSRect(
                x: corner.x - size.width, y: corner.y - size.height,
                width: size.width, height: size.height),
            display: true)
        host?.syncHover()
    }

    // MARK: Dragging

    /// Follows the mouse in screen coordinates; view coordinates shift as the panel moves.
    /// `translation` is only trusted on the first call, before the panel has moved.
    func dragChanged(translation: CGSize) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil {
            // Screen y points up, SwiftUI y points down.
            let pressed = NSPoint(x: mouse.x - translation.width, y: mouse.y + translation.height)
            dragStart = (pressed, panel.frame.origin)
        }
        guard let start = dragStart else { return }
        panel.setFrameOrigin(
            NSPoint(
                x: start.origin.x + mouse.x - start.mouse.x,
                y: start.origin.y + mouse.y - start.mouse.y))
    }

    func dragEnded() {
        guard dragStart != nil, let frame = panel?.frame else { return }
        dragStart = nil
        defaults.set(Double(frame.maxX), forKey: Self.anchorXKey)
        defaults.set(Double(frame.maxY), forKey: Self.anchorYKey)
        // Applies a size change that arrived mid-drag, and snaps back if dropped off-screen.
        place()
    }
}

/// Rows of up to `columns` square tiles; a short last row hugs the trailing edge.
/// One flat layout keeps each tile's identity while a drag moves it between rows.
private struct MiniTileRows: Layout {
    let columns: Int
    let side: CGFloat
    let spacing: CGFloat

    func size(count: Int) -> CGSize {
        guard count > 0 else { return .zero }
        let rows = (count + columns - 1) / columns
        return CGSize(
            width: CGFloat(min(count, columns)) * (side + spacing) - spacing,
            height: CGFloat(rows) * (side + spacing) - spacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        size(count: subviews.count)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (index, subview) in subviews.enumerated() {
            let row = index / columns
            let inRow = min(columns, subviews.count - row * columns)
            let fromTrailing = CGFloat(inRow - index % columns)
            subview.place(
                at: CGPoint(
                    x: bounds.maxX - fromTrailing * (side + spacing) + spacing,
                    y: bounds.minY + CGFloat(row) * (side + spacing)),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: side, height: side))
        }
    }
}

/// Compact always-on-top copy of the tile grid: one small square per activity.
struct MiniPanelView: View {
    let model: AppModel
    let controller: MiniPanelController
    @State private var reorder = TileReorder()

    private static let side: CGFloat = 54
    private static let gridSpace = "miniGrid"
    private static let layout = MiniTileRows(columns: 6, side: side, spacing: 4)

    var body: some View {
        let hovering = controller.hovering
        let tiles = [Activity.countdown] + reorder.ordered(model.state.tasks) + [Activity.none]
        HStack(spacing: Self.layout.spacing) {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 10)
                .help("Drag to move")
                .accessibilityHidden(true)
            Self.layout {
                ForEach(tiles) { activity in
                    let tile = MiniTile(
                        model: model, activity: activity,
                        isSelectionSuppressed: reorder.suppressesSelection(of: activity.id)
                    )
                    .frame(width: Self.side, height: Self.side)
                    if activity.kind == .task {
                        tile
                            .opacity(reorder.draggedID == activity.id ? 0.12 : 1)
                            .reportsTileFrame(activity.id, in: Self.gridSpace)
                            // Dragging a task tile reorders it, here and in the main window.
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.gridSpace))
                                    .onChanged { updateTaskDrag(activity.id, at: $0.location) }
                                    .onEnded { _ in finishTaskDrag() }
                            )
                    } else {
                        tile
                    }
                }
                MiniBankTile(model: model)
                    .frame(width: Self.side, height: Self.side)
            }
            // +1 for the bank tile.
            .overlay(alignment: .topLeading) { liftedTile(gridSize: Self.layout.size(count: tiles.count + 1)) }
            .coordinateSpace(name: Self.gridSpace)
            .onPreferenceChange(TileFramePreferenceKey.self) { reorder.frames = $0 }
        }
        .padding(5)
        // Fully transparent pixels would let clicks fall through, so the backing is tinted.
        .background(RoundedRectangle(cornerRadius: 11).fill(.black.opacity(0.35)))
        .contentShape(RoundedRectangle(cornerRadius: 11))
        // The grip and the gaps move the panel; the tiles keep their clicks.
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { controller.dragChanged(translation: $0.translation) }
                .onEnded { _ in controller.dragEnded() }
        )
        .opacity(controller.clickThrough ? 0.35 : (hovering ? 1 : 0.6))
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            Toggle(
                "Click-Through (turn off from the menu bar)",
                isOn: Binding(
                    get: { controller.clickThrough },
                    set: { controller.setClickThrough($0) }))
            Button("Reset Position") { controller.resetPosition() }
            Button("Hide Mini Panel") { controller.setVisible(false) }
        }
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            controller.contentSizeChanged($0)
        }
    }

    /// Copy of the dragged tile under the pointer, kept inside the grid so the panel's
    /// edge does not clip it.
    @ViewBuilder
    private func liftedTile(gridSize: CGSize) -> some View {
        if let id = reorder.draggedID, let task = model.state.tasks.first(where: { $0.id == id }) {
            let center = reorder.liftedCenter(side: Self.side)
            let half = Self.side / 2
            MiniTile(model: model, activity: task, isSelectionSuppressed: true)
                .frame(width: Self.side, height: Self.side)
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                .position(
                    x: min(max(center.x, half), max(half, gridSize.width - half)),
                    y: min(max(center.y, half), max(half, gridSize.height - half)))
                .allowsHitTesting(false)
        }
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

/// Read-only banked money, valued at today's wage.
private struct MiniBankTile: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "banknote")
                .font(.system(size: 10, weight: .bold))
            Text(MoneyFormat.format(model.bankedDollars))
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color.dollarGreen)
        }
        .foregroundStyle(.white)
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.3)))
        .overlay(alignment: .topTrailing) {
            if model.wageNeedsReview {
                Circle().fill(.orange).frame(width: 7, height: 7).padding(4)
            }
        }
        .help("Bank: \(MoneyFormat.format(model.bankedDollars)) (\(DurationFormat.format(model.state.bankedSeconds)))")
    }
}

private struct MiniTile: View {
    let model: AppModel
    let activity: Activity
    /// Set while the tile is being dragged, so the mouse-up does not switch task.
    var isSelectionSuppressed = false

    var body: some View {
        let isActive = model.state.activeID == activity.id
        let isCountdown = activity.kind == .countdown
        let title = isCountdown ? "Free time" : activity.name
        Button {
            guard !isSelectionSuppressed else { return }
            if isCountdown {
                model.toggleCountdown()
            } else {
                model.select(id: activity.id)
            }
        } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(isCountdown ? 1 : 3)
                    .minimumScaleFactor(0.6)
                if isCountdown {
                    BalanceText(model: model)
                        .font(.system(size: 10, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .padding(3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(ActivityButtonStyle(isActive: isActive, cornerRadius: 8))
        .overlay {
            if isActive {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2)
            }
        }
        .help(title)
        .accessibilityValue(isActive ? "active" : "inactive")
    }
}

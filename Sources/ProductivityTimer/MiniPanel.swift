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

/// Compact always-on-top copy of the tile grid: one small square per activity.
struct MiniPanelView: View {
    let model: AppModel
    let controller: MiniPanelController

    private static let side: CGFloat = 54
    private static let spacing: CGFloat = 4
    private static let maxColumns = 6

    private var rows: [[Activity]] {
        let all = model.state.allActivities
        return stride(from: 0, to: all.count, by: Self.maxColumns).map {
            Array(all[$0..<min($0 + Self.maxColumns, all.count)])
        }
    }

    var body: some View {
        let hovering = controller.hovering
        HStack(spacing: Self.spacing) {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 10)
                .help("Drag to move")
                .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: Self.spacing) {
                ForEach(rows, id: \.first?.id) { row in
                    HStack(spacing: Self.spacing) {
                        ForEach(row) { activity in
                            MiniTile(model: model, activity: activity)
                                .frame(width: Self.side, height: Self.side)
                        }
                    }
                }
            }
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
}

private struct MiniTile: View {
    let model: AppModel
    let activity: Activity

    var body: some View {
        let isActive = model.state.activeID == activity.id
        let isCountdown = activity.kind == .countdown
        let title = isCountdown ? "Free time" : activity.name
        Button {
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

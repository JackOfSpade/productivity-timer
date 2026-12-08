import SwiftUI
import TimerCore

/// Drag-to-reorder state shared by the main tile grid and the mini panel.
struct TileReorder {
    /// Task order while a drag is in flight; the model is only updated on drop.
    var order: [UUID]?
    private(set) var draggedID: UUID?
    /// Stays set briefly after a drop so the mouse-up that ends a drag does not select the tile.
    private(set) var recentID: UUID?
    /// Task tile frames in the grid's coordinate space.
    var frames: [UUID: CGRect] = [:]
    private var location = CGPoint.zero
    /// Where inside the dragged tile the pointer grabbed it.
    private var pointerOffset = CGSize.zero

    func suppressesSelection(of id: UUID) -> Bool {
        draggedID == id || recentID == id
    }

    /// The tasks in drag order; tasks added mid-drag go last.
    func ordered(_ tasks: [Activity]) -> [Activity] {
        guard let order else { return tasks }
        let tasksByID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let known = Set(order)
        return order.compactMap { tasksByID[$0] } + tasks.filter { !known.contains($0.id) }
    }

    /// Centre of the lifted copy of the dragged tile, which follows the pointer.
    func liftedCenter(side: Double) -> CGPoint {
        CGPoint(
            x: location.x - pointerOffset.width + side / 2,
            y: location.y - pointerOffset.height + side / 2)
    }

    /// Tracks the pointer and returns the new order once it enters another task's tile.
    mutating func drag(_ id: UUID, to point: CGPoint, tasks: [Activity]) -> [UUID]? {
        if draggedID == nil {
            draggedID = id
            recentID = id
            order = tasks.map(\.id)
            let origin = frames[id]?.origin ?? point
            pointerOffset = CGSize(width: point.x - origin.x, height: point.y - origin.y)
        }
        location = point
        guard draggedID == id,
            let targetID = frames.first(where: { $0.key != id && $0.value.contains(point) })?.key,
            var ids = order,
            let source = ids.firstIndex(of: id),
            let destination = ids.firstIndex(of: targetID),
            source != destination
        else { return nil }
        ids.move(
            fromOffsets: IndexSet(integer: source),
            toOffset: destination > source ? destination + 1 : destination)
        return ids
    }

    /// Ends the drag and returns the order to save, if a drag was in flight.
    mutating func drop() -> [UUID]? {
        defer {
            draggedID = nil
            order = nil
        }
        return order
    }

    /// Lets the tile be selected again, unless another drag has started since.
    mutating func clearRecent(_ id: UUID?) {
        if recentID == id { recentID = nil }
    }
}

struct TileFramePreferenceKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    /// Reports this tile's frame in the named coordinate space, for `TileReorder.frames`.
    func reportsTileFrame(_ id: UUID, in space: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TileFramePreferenceKey.self,
                    value: [id: proxy.frame(in: .named(space))])
            }
        }
    }
}

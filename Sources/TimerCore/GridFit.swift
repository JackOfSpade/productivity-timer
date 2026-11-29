public enum GridFit {
    /// Picks the column count that maximizes the square tile side for `count` tiles in the given area.
    public static func bestFit(count: Int, width: Double, height: Double, spacing: Double) -> (columns: Int, side: Double) {
        guard count > 0 else { return (0, 0) }
        var best = (columns: 1, side: -Double.infinity)
        for c in 1...count {
            let r = (count + c - 1) / c
            let w = (width - Double(c - 1) * spacing) / Double(c)
            let h = (height - Double(r - 1) * spacing) / Double(r)
            let side = max(0, min(w, h))
            if side > best.side { best = (c, side) }
        }
        return best
    }
}

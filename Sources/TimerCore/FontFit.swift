public enum FontFit {
    /// Binary-searches the largest size in `[min, max]` for which `fits` is true.
    /// Assumes `fits` is monotone (true for small sizes, false for large ones).
    /// Returns `max` if `fits(max)`, `min` if `!fits(min)`; otherwise a size `v` with `fits(v)`
    /// true and within `tolerance` of the threshold.
    public static func largest(min: Double, max: Double, tolerance: Double = 0.5, fits: (Double) -> Bool) -> Double {
        if max <= min { return min }
        if fits(max) { return max }
        if !fits(min) { return min }
        let tol = Swift.max(tolerance, 1e-9)
        var lo = min  // fits(lo) is true
        var hi = max  // fits(hi) is false
        while hi - lo > tol {
            let mid = (lo + hi) / 2
            if fits(mid) { lo = mid } else { hi = mid }
        }
        return lo
    }
}

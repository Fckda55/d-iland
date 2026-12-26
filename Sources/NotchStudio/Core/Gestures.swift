import AppKit

/// Turns two-finger swipes into actions. Positive `right` and `up` mean the fingers moved right and up.
struct SwipeTracker {
    enum Action: Equatable { case next, previous, volume(Double) }
    private enum Axis { case undecided, horizontal, vertical }
    private var axis = Axis.undecided
    private var right = 0.0
    private var up = 0.0
    private var fired = false

    var isVertical: Bool { axis == .vertical }
    var isHorizontal: Bool { axis == .horizontal }

    mutating func begin() { self = SwipeTracker() }

    mutating func move(right dx: Double, up dy: Double) -> Action? {
        right += dx
        up += dy
        if axis == .undecided {
            guard max(abs(right), abs(up)) > 6 else { return nil }
            axis = abs(right) > abs(up) ? .horizontal : .vertical
            // Start from here, so the first movement does not make the volume jump.
            return nil
        }
        if axis == .vertical { return dy == 0 ? nil : .volume(dy / 260) }
        guard !fired, abs(right) > 45 else { return nil }
        fired = true
        return right < 0 ? .next : .previous
    }
}

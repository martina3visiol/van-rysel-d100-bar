import Foundation

enum PowerEdit {
    static func shortcut(from watts: Int, change: Int, range: FTMS.Range) -> Int {
        let clamped = min(max(watts + change, range.minimum), range.maximum)
        return range.minimum + (clamped - range.minimum) / range.increment * range.increment
    }
}

struct DigitClicks {
    private struct BoundaryClick {
        let watts: Int
        let place: Int
        let change: Int
        let time: TimeInterval
    }

    private var boundary: BoundaryClick?

    mutating func press(watts: Int, place: Int, change: Int, at time: TimeInterval, interval: TimeInterval) -> Int {
        let digit = watts / place % 10
        let next = digit + change
        if (0...9).contains(next) {
            boundary = nil
            return watts + change * place
        }
        if let boundary, boundary.watts == watts, boundary.place == place,
           boundary.change == change, time - boundary.time <= interval {
            self.boundary = nil
            let wrapped = (next + 10) % 10
            return watts + (wrapped - digit) * place
        }
        boundary = BoundaryClick(watts: watts, place: place, change: change, time: time)
        return watts
    }
}

struct KeyHold {
    enum Direction: UInt32 {
        case decrease = 1
        case increase = 2

        var watts: Int { self == .decrease ? -10 : 10 }
    }

    static let initialDelay: TimeInterval = 1
    static let interval: TimeInterval = 0.5
    private var pressed: Set<Direction> = []
    private(set) var repeating: Direction?

    mutating func press(_ direction: Direction) -> Bool {
        guard pressed.insert(direction).inserted else { return false }
        repeating = direction
        return true
    }

    mutating func release(_ direction: Direction) {
        pressed.remove(direction)
        if repeating == direction { cancelRepeat() }
    }

    mutating func cancelRepeat() {
        repeating = nil
    }
}

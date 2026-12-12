import Foundation

/// How often the live poll runs. Each poll makes the container system list every
/// container and sample every running one, so with nothing on screen but the menu bar
/// readout it runs five times less often.
enum LivePollPace: Equatable, Sendable {
    /// A window or the menu bar popover is on screen.
    case showing
    /// Only the menu bar readout is.
    case background

    init(isShowing: Bool) {
        self = isShowing ? .showing : .background
    }

    var interval: Duration {
        switch self {
        case .showing: .seconds(2)
        case .background: .seconds(10)
        }
    }

    /// How late a poll may run, so the system can line it up with its other work.
    var tolerance: Duration {
        switch self {
        case .showing: .milliseconds(200)
        case .background: .seconds(1)
        }
    }

    /// How many graph columns a sample taken `elapsed` seconds after the last one fills.
    /// A column is one poll at the `showing` pace, so a background poll, whose rates are
    /// averages over its 10 seconds, fills five and the graphs keep their time scale.
    static func columns(elapsed: TimeInterval?) -> Int {
        guard let elapsed else { return 1 }
        let column = TimeInterval(LivePollPace.showing.interval.components.seconds)
        let most = Int(LivePollPace.background.interval.components.seconds) / Int(column)
        return min(max(1, Int((elapsed / column).rounded())), most)
    }
}

import Foundation
import Combine

// MARK: - The games' own feeds

/// The flying game for its screen: the world this instant, plus what the
/// drawing needs to remember (where Wakey has been, when the last point and
/// the last crash happened).
@MainActor
final class FlightFeed: ObservableObject {
    struct Snapshot {
        var game: FlightGame
        var status: HeadTracker.Status
        var time: TimeInterval
        /// Recent heights, against how far the world had scrolled.
        var trail: [(distance: Double, y: Double)]
        var scoredAt: TimeInterval
        var crashedAt: TimeInterval
    }

    @Published private(set) var snapshot: Snapshot?

    func clear() { snapshot = nil }

    func update(_ tracker: FlightTracker, events: [TrackerEvent], at now: TimeInterval) {
        let game = tracker.game
        var next = snapshot ?? Snapshot(game: game, status: tracker.head.status, time: now, trail: [],
                                        scoredAt: -.infinity, crashedAt: -.infinity)
        next.game = game
        next.status = tracker.head.status
        next.time = now
        for event in events {
            if case .rep = event { next.scoredAt = now }
            if case .crashed = event { next.crashedAt = now }
        }
        if game.phase == .flying {
            if let last = next.trail.last, game.distance - last.distance < 0.012 {} else {
                next.trail.append((game.distance, game.wakeyY))
            }
            next.trail.removeAll { game.distance - $0.distance > 0.2 || $0.distance > game.distance }
        }
        snapshot = next
    }
}

/// How lively the dance floor is, 0 … 1.5 (1 = enough to run the clock).
@MainActor
final class DanceFeed: ObservableObject {
    @Published var intensity = 0.0
}

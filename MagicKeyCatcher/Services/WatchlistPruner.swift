import Foundation

enum WatchlistPruner {
    /// Drops dates that are already past in Disneyland local time. Today in
    /// `America/Los_Angeles` is kept, including after UTC has rolled to the next day.
    static func prune(_ items: [WatchlistItem], now: Date = Date()) -> [WatchlistItem] {
        items.filter { !ParkCalendar.isBeforeToday($0.date, now: now) }
    }
}

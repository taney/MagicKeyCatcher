import Foundation

enum WatchlistPruner {
    /// Drops dates that are already past in Disneyland local time. Today in
    /// `America/Los_Angeles` is kept, including after UTC has rolled to the next day.
    static func prune(_ items: [WatchlistItem], now: Date = Date()) -> [WatchlistItem] {
        items.filter { item in
            // Keep a row whose date is not a calendar day. Dropping it would
            // erase the watchlist if a stored value failed to parse.
            guard ParkCalendar.date(from: item.date) != nil else { return true }
            return !ParkCalendar.isBeforeToday(item.date, now: now)
        }
    }
}

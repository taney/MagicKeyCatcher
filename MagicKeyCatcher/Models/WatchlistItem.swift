import Foundation

struct WatchlistItem: Identifiable, Codable, Hashable {
    var id: UUID
    var date: String
    var parkPreference: ParkPreference
    var createdAt: Date
    var lastVerifiedAvailable: Bool
    var lastCheckedAt: Date?
    var lastSource: AvailabilitySource?

    init(
        id: UUID = UUID(),
        date: String,
        parkPreference: ParkPreference,
        createdAt: Date = Date(),
        lastVerifiedAvailable: Bool = false,
        lastCheckedAt: Date? = nil,
        lastSource: AvailabilitySource? = nil
    ) {
        self.id = id
        self.date = date
        self.parkPreference = parkPreference
        self.createdAt = createdAt
        self.lastVerifiedAvailable = lastVerifiedAvailable
        self.lastCheckedAt = lastCheckedAt
        self.lastSource = lastSource
    }
}

enum WatchlistMatcher {
    static func item(_ item: WatchlistItem, matches result: DateAvailabilityResult) -> Bool {
        item.date == result.date && item.parkPreference == result.parkPreference
    }

    static func matchingResults(
        watchlist: [WatchlistItem],
        results: [DateAvailabilityResult]
    ) -> [(WatchlistItem, DateAvailabilityResult)] {
        watchlist.compactMap { item in
            guard let result = results.first(where: { Self.item(item, matches: $0) }) else {
                return nil
            }
            return (item, result)
        }
    }

    static func newlyVerified(
        previous: [WatchlistItem],
        updated: [WatchlistItem]
    ) -> [WatchlistItem] {
        updated.filter { item in
            guard item.lastSource == .verifiedSignedIn, item.lastVerifiedAvailable else {
                return false
            }
            let prior = previous.first(where: { $0.id == item.id })
            return prior?.lastVerifiedAvailable != true
        }
    }
}

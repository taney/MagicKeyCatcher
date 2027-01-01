import Foundation

struct WatchlistItem: Identifiable, Codable, Hashable {
    var id: UUID
    var date: String
    var parkPreference: ParkPreference
    var createdAt: Date
    var lastVerifiedAvailable: Bool
    var lastCheckedAt: Date?
    var lastSource: AvailabilitySource?
    var lastResultStale: Bool
    var lastAvailableParks: [String]
    var lastSelectedPassCount: Int

    init(
        id: UUID = UUID(),
        date: String,
        parkPreference: ParkPreference,
        createdAt: Date = Date(),
        lastVerifiedAvailable: Bool = false,
        lastCheckedAt: Date? = nil,
        lastSource: AvailabilitySource? = nil,
        lastResultStale: Bool = false,
        lastAvailableParks: [String] = [],
        lastSelectedPassCount: Int = 0
    ) {
        self.id = id
        self.date = date
        self.parkPreference = parkPreference
        self.createdAt = createdAt
        self.lastVerifiedAvailable = lastVerifiedAvailable
        self.lastCheckedAt = lastCheckedAt
        self.lastSource = lastSource
        self.lastResultStale = lastResultStale
        self.lastAvailableParks = lastAvailableParks
        self.lastSelectedPassCount = lastSelectedPassCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(String.self, forKey: .date)
        parkPreference = try container.decode(ParkPreference.self, forKey: .parkPreference)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastVerifiedAvailable = try container.decodeIfPresent(Bool.self, forKey: .lastVerifiedAvailable) ?? false
        lastCheckedAt = try container.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        lastSource = try container.decodeIfPresent(AvailabilitySource.self, forKey: .lastSource)
        lastResultStale = try container.decodeIfPresent(Bool.self, forKey: .lastResultStale) ?? false
        lastAvailableParks = try container.decodeIfPresent([String].self, forKey: .lastAvailableParks) ?? []
        lastSelectedPassCount = try container.decodeIfPresent(Int.self, forKey: .lastSelectedPassCount) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(parkPreference, forKey: .parkPreference)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(lastVerifiedAvailable, forKey: .lastVerifiedAvailable)
        try container.encodeIfPresent(lastCheckedAt, forKey: .lastCheckedAt)
        try container.encodeIfPresent(lastSource, forKey: .lastSource)
        try container.encode(lastResultStale, forKey: .lastResultStale)
        try container.encode(lastAvailableParks, forKey: .lastAvailableParks)
        try container.encode(lastSelectedPassCount, forKey: .lastSelectedPassCount)
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, parkPreference, createdAt
        case lastVerifiedAvailable, lastCheckedAt, lastSource
        case lastResultStale, lastAvailableParks, lastSelectedPassCount
    }

    func restoredResult() -> DateAvailabilityResult? {
        guard let lastCheckedAt, let lastSource else { return nil }
        _ = lastCheckedAt
        return DateAvailabilityResult(
            date: date,
            parkPreference: parkPreference,
            verifiedAvailable: lastSource == .verifiedSignedIn && lastVerifiedAvailable,
            publicCalendarAvailable: lastSource == .publicCalendarUnverified ? lastVerifiedAvailable : nil,
            source: lastSource,
            availableParks: lastAvailableParks,
            perPassAvailability: [:],
            selectedPassCount: lastSelectedPassCount,
            isStale: lastResultStale
        )
    }
}

enum WatchlistMerge {
    /// One watch per date. A second park choice for that date becomes one Either watch.
    static func merged(_ items: [WatchlistItem]) -> [WatchlistItem] {
        var byDate: [String: WatchlistItem] = [:]
        for item in items.sorted(by: { $0.createdAt < $1.createdAt }) {
            if var existing = byDate[item.date] {
                if existing.parkPreference != item.parkPreference {
                    existing.parkPreference = .either
                }
                if item.lastCheckedAt ?? .distantPast > existing.lastCheckedAt ?? .distantPast {
                    existing.lastVerifiedAvailable = item.lastVerifiedAvailable
                    existing.lastCheckedAt = item.lastCheckedAt
                    existing.lastSource = item.lastSource
                    existing.lastResultStale = item.lastResultStale
                    existing.lastAvailableParks = item.lastAvailableParks
                    existing.lastSelectedPassCount = item.lastSelectedPassCount
                }
                byDate[item.date] = existing
            } else {
                byDate[item.date] = item
            }
        }
        return byDate.values.sorted { $0.date < $1.date }
    }

    static func label(preference: ParkPreference, availableParks: [String]) -> String {
        switch preference {
        case .disneylandPark:
            return "DL"
        case .californiaAdventure:
            return "DCA"
        case .either:
            let parks = Set(availableParks)
            let dl = parks.contains(ParkPreference.disneylandPark.rawValue)
            let dca = parks.contains(ParkPreference.californiaAdventure.rawValue)
            if dl && dca { return "DL + DCA available" }
            if dl { return "DL available" }
            if dca { return "DCA available" }
            return "Either Park"
        }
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

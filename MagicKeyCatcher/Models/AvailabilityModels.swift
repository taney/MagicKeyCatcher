import Foundation

enum AvailabilitySource: String, Codable, Equatable {
    case verifiedSignedIn
    case publicCalendarUnverified
}

struct ParkDayStatus: Equatable, Hashable, Codable {
    var parkId: String
    var available: Bool
    var blocked: Bool
    var fullyBooked: Bool
}

struct DayAvailability: Equatable, Hashable, Codable {
    var date: String
    var parks: [String: ParkDayStatus]

    var availableParkIds: Set<String> {
        Set(parks.values.filter { $0.available && !$0.blocked }.map(\.parkId))
    }

    func isAvailable(for preference: ParkPreference) -> Bool {
        preference.matches(availableParks: availableParkIds)
    }
}

struct PassCalendar: Equatable {
    var visualId: String
    var sku: String
    var days: [String: DayAvailability]
}

struct DateAvailabilityResult: Equatable, Identifiable, Codable {
    var date: String
    var parkPreference: ParkPreference
    var verifiedAvailable: Bool
    var publicCalendarAvailable: Bool?
    var source: AvailabilitySource
    var availableParks: [String]
    var perPassAvailability: [String: Bool]
    var selectedPassCount: Int
    var isStale: Bool = false

    var id: String { "\(date)-\(parkPreference.rawValue)" }

    init(
        date: String,
        parkPreference: ParkPreference,
        verifiedAvailable: Bool,
        publicCalendarAvailable: Bool?,
        source: AvailabilitySource,
        availableParks: [String],
        perPassAvailability: [String: Bool],
        selectedPassCount: Int,
        isStale: Bool = false
    ) {
        self.date = date
        self.parkPreference = parkPreference
        self.verifiedAvailable = verifiedAvailable
        self.publicCalendarAvailable = publicCalendarAvailable
        self.source = source
        self.availableParks = availableParks
        self.perPassAvailability = perPassAvailability
        self.selectedPassCount = selectedPassCount
        self.isStale = isStale
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(String.self, forKey: .date)
        parkPreference = try container.decode(ParkPreference.self, forKey: .parkPreference)
        verifiedAvailable = try container.decode(Bool.self, forKey: .verifiedAvailable)
        publicCalendarAvailable = try container.decodeIfPresent(Bool.self, forKey: .publicCalendarAvailable)
        source = try container.decode(AvailabilitySource.self, forKey: .source)
        availableParks = try container.decode([String].self, forKey: .availableParks)
        perPassAvailability = try container.decode([String: Bool].self, forKey: .perPassAvailability)
        selectedPassCount = try container.decode(Int.self, forKey: .selectedPassCount)
        isStale = try container.decodeIfPresent(Bool.self, forKey: .isStale) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(parkPreference, forKey: .parkPreference)
        try container.encode(verifiedAvailable, forKey: .verifiedAvailable)
        try container.encodeIfPresent(publicCalendarAvailable, forKey: .publicCalendarAvailable)
        try container.encode(source, forKey: .source)
        try container.encode(availableParks, forKey: .availableParks)
        try container.encode(perPassAvailability, forKey: .perPassAvailability)
        try container.encode(selectedPassCount, forKey: .selectedPassCount)
        try container.encode(isStale, forKey: .isStale)
    }

    private enum CodingKeys: String, CodingKey {
        case date, parkPreference, verifiedAvailable, publicCalendarAvailable
        case source, availableParks, perPassAvailability, selectedPassCount, isStale
    }

    var isFalsePositive: Bool {
        (publicCalendarAvailable == true) && !verifiedAvailable && source == .verifiedSignedIn
    }

    var badgeTitle: String {
        let base: String
        switch source {
        case .verifiedSignedIn:
            base = verifiedAvailable ? "Verified Available" : "Verified Unavailable"
        case .publicCalendarUnverified:
            base = "Public Calendar (Unverified)"
        }
        return isStale ? "\(base) · Stale" : base
    }
}

struct AvailabilitySnapshot: Equatable, Codable {
    var fetchedAt: Date
    var source: AvailabilitySource
    var signedIn: Bool
    var resultsByDate: [String: DateAvailabilityResult]
    var errorMessage: String?
}

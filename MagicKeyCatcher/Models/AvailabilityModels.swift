import Foundation

enum AvailabilitySource: String, Codable, Equatable {
    case verifiedSignedIn
    case publicCalendarUnverified
}

struct ParkDayStatus: Equatable, Hashable {
    var parkId: String
    var available: Bool
    var blocked: Bool
    var fullyBooked: Bool
}

struct DayAvailability: Equatable, Hashable {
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

struct DateAvailabilityResult: Equatable, Identifiable {
    var date: String
    var parkPreference: ParkPreference
    var verifiedAvailable: Bool
    var publicCalendarAvailable: Bool?
    var source: AvailabilitySource
    var availableParks: [String]
    var perPassAvailability: [String: Bool]
    var selectedPassCount: Int

    var id: String { "\(date)-\(parkPreference.rawValue)" }

    var isFalsePositive: Bool {
        (publicCalendarAvailable == true) && !verifiedAvailable && source == .verifiedSignedIn
    }

    var badgeTitle: String {
        switch source {
        case .verifiedSignedIn:
            return verifiedAvailable ? "Verified Available" : "Verified Unavailable"
        case .publicCalendarUnverified:
            return "Public Calendar (Unverified)"
        }
    }
}

struct AvailabilitySnapshot: Equatable {
    var fetchedAt: Date
    var source: AvailabilitySource
    var signedIn: Bool
    var resultsByDate: [String: DateAvailabilityResult]
    var errorMessage: String?
}

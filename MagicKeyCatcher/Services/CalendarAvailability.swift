import Foundation

enum CalendarDayKind: Equatable {
    case available(parks: ParkAvailabilityLabel)
    case soldOut
    case blockedOut
    case past
    case notChecked
    case loading
}

enum ParkAvailabilityLabel: String, Equatable {
    case disneyland = "DL"
    case californiaAdventure = "DCA"
    case both = "Both"
}

enum CalendarParkFilter {
    /// DL, DCA, and one Either. The calendar filter must not repeat Either.
    static let choices: [ParkPreference] = [.disneylandPark, .californiaAdventure, .either]
}

enum CalendarAvailability {
    static func kind(
        date: String,
        day: DayAvailability?,
        preference: ParkPreference,
        verified: DateAvailabilityResult?,
        loading: Bool,
        today: String = ParkCalendar.todayString()
    ) -> CalendarDayKind {
        if date < today { return .past }
        guard let day else { return loading ? .loading : .notChecked }

        let relevant = parks(for: preference)
        let statuses = relevant.compactMap { day.parks[$0] }
        if !statuses.isEmpty && statuses.allSatisfy(\.blocked) {
            return .blockedOut
        }

        if let verified, verified.source == .verifiedSignedIn, !verified.isStale {
            let parkOpen: Bool
            if preference == .either || verified.parkPreference == preference {
                parkOpen = verified.verifiedAvailable
            } else {
                // An Either result lists the parks the whole party can book.
                // A day that is Both under Either is open for DL and for DCA.
                parkOpen = verified.verifiedAvailable && verified.availableParks.contains(preference.rawValue)
            }
            if parkOpen {
                return .available(parks: label(for: Set(verified.availableParks), preference: preference))
            }
            if verified.parkPreference == preference || verified.parkPreference == .either {
                if statuses.contains(where: \.blocked) && !day.isAvailable(for: preference) {
                    return .blockedOut
                }
                return .soldOut
            }
        }

        if day.isAvailable(for: preference) {
            return .available(parks: label(for: day.availableParkIds, preference: preference))
        }
        if statuses.contains(where: \.blocked) {
            return .blockedOut
        }
        return .soldOut
    }

    static func productType(from passType: String) -> String? {
        let lowered = passType.lowercased()
        if lowered.contains("imagine") { return "imagine-key-pass" }
        if lowered.contains("inspire") { return "inspire-key-pass" }
        if lowered.contains("believe") { return "believe-key-pass" }
        if lowered.contains("enchant") { return "enchant-key-pass" }
        if lowered.contains("dream") { return "dream-key-pass" }
        return nil
    }

    private static func parks(for preference: ParkPreference) -> [String] {
        switch preference {
        case .disneylandPark: return [ParkPreference.disneylandPark.rawValue]
        case .californiaAdventure: return [ParkPreference.californiaAdventure.rawValue]
        case .either: return [ParkPreference.disneylandPark.rawValue, ParkPreference.californiaAdventure.rawValue]
        }
    }

    static func label(for parks: Set<String>, preference: ParkPreference) -> ParkAvailabilityLabel {
        let dl = parks.contains(ParkPreference.disneylandPark.rawValue)
        let dca = parks.contains(ParkPreference.californiaAdventure.rawValue)
        switch preference {
        case .disneylandPark:
            return .disneyland
        case .californiaAdventure:
            return .californiaAdventure
        case .either:
            if dl && dca { return .both }
            if dca { return .californiaAdventure }
            return .disneyland
        }
    }

    /// Book stays hidden for a stale result, a blocked day, or a date the party cannot reserve.
    static func canBook(
        date: String,
        day: DayAvailability?,
        preference: ParkPreference,
        result: DateAvailabilityResult?
    ) -> Bool {
        guard let result, result.source == .verifiedSignedIn, result.verifiedAvailable, !result.isStale else {
            return false
        }
        guard let day else { return true }
        let kind = kind(date: date, day: day, preference: preference, verified: result, loading: false)
        if case .available = kind { return true }
        return false
    }

    /// Exact park key only. A Disneyland filter never reads the California Adventure result.
    static func verifiedResult(
        day: String,
        park: ParkPreference,
        results: [String: DateAvailabilityResult]
    ) -> DateAvailabilityResult? {
        if let exact = results["\(day)|\(park.rawValue)"], exact.source == .verifiedSignedIn, exact.parkPreference == park {
            return exact
        }
        return nil
    }
}

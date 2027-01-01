import Foundation

enum AvailabilityIntersection {
    /// A date is verified available only when every selected pass can book the requested park preference.
    static func verifiedAvailable(
        perPassDays: [String: DayAvailability],
        selectedVisualIds: [String],
        preference: ParkPreference
    ) -> Bool {
        guard !selectedVisualIds.isEmpty else { return false }
        let days = selectedVisualIds.compactMap { perPassDays[$0] }
        guard days.count == selectedVisualIds.count else { return false }
        switch preference {
        case .either:
            // Either Park is open only when the whole party shares at least one park.
            let common = days.dropFirst().reduce(days[0].availableParkIds) { $0.intersection($1.availableParkIds) }
            return !common.isEmpty
        case .disneylandPark, .californiaAdventure:
            return days.allSatisfy { $0.isAvailable(for: preference) }
        }
    }

    static func intersect(
        calendars: [PassCalendar],
        selectedVisualIds: [String],
        preference: ParkPreference,
        publicDays: [DayAvailability] = []
    ) -> [DateAvailabilityResult] {
        let selected = selectedVisualIds
        let publicMap = Dictionary(uniqueKeysWithValues: publicDays.map { ($0.date, $0) })
        var dates = Set(calendars.flatMap { $0.days.keys })
        dates.formUnion(publicMap.keys)

        return dates.sorted().map { date in
            var perPassDays: [String: DayAvailability] = [:]
            var perPassAvailability: [String: Bool] = [:]
            var parkSets: [Set<String>] = []

            for visualId in selected {
                let day = calendars.first(where: { $0.visualId == visualId })?.days[date]
                if let day {
                    perPassDays[visualId] = day
                    parkSets.append(day.availableParkIds)
                }
                perPassAvailability[visualId] = day?.isAvailable(for: preference) == true
            }

            let verified = verifiedAvailable(
                perPassDays: perPassDays,
                selectedVisualIds: selected,
                preference: preference
            )
            let intersectionParks = parkSets.dropFirst().reduce(parkSets.first ?? []) { $0.intersection($1) }
            let publicAvailable = publicMap[date].map { $0.isAvailable(for: preference) }

            return DateAvailabilityResult(
                date: date,
                parkPreference: preference,
                verifiedAvailable: verified,
                publicCalendarAvailable: publicAvailable,
                source: .verifiedSignedIn,
                availableParks: Array(intersectionParks).sorted(),
                perPassAvailability: perPassAvailability,
                selectedPassCount: selected.count
            )
        }
    }

    static func publicPreview(
        days: [DayAvailability],
        preference: ParkPreference
    ) -> [DateAvailabilityResult] {
        days.map { day in
            DateAvailabilityResult(
                date: day.date,
                parkPreference: preference,
                verifiedAvailable: false,
                publicCalendarAvailable: day.isAvailable(for: preference),
                source: .publicCalendarUnverified,
                availableParks: Array(day.availableParkIds).sorted(),
                perPassAvailability: [:],
                selectedPassCount: 0
            )
        }
    }

    static func isFalsePositive(publicOpen: Bool, signedInVerifiedOpen: Bool) -> Bool {
        publicOpen && !signedInVerifiedOpen
    }
}

import Foundation

enum ParkPreference: String, Codable, CaseIterable, Identifiable, Hashable {
    case disneylandPark = "DLR_DP"
    case californiaAdventure = "DLR_CA"
    case either = "EITHER"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .disneylandPark: return "Disneyland Park"
        case .californiaAdventure: return "Disney California Adventure"
        case .either: return "Either Park"
        }
    }

    var shortName: String {
        switch self {
        case .disneylandPark: return "DL"
        case .californiaAdventure: return "DCA"
        case .either: return "Either"
        }
    }

    func matches(availableParks: Set<String>) -> Bool {
        switch self {
        case .either:
            return availableParks.contains(ParkPreference.disneylandPark.rawValue)
                || availableParks.contains(ParkPreference.californiaAdventure.rawValue)
        case .disneylandPark, .californiaAdventure:
            return availableParks.contains(rawValue)
        }
    }
}

enum ParkCalendar {
    static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func todayString(now: Date = Date()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func isBeforeToday(_ day: String, now: Date = Date()) -> Bool {
        day < todayString(now: now)
    }

    static func date(from day: String) -> Date? {
        dayFormatter.date(from: day)
    }

    static func displayString(for day: String) -> String {
        guard let date = date(from: day) else { return day }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    static func addingMonths(_ months: Int, to date: Date = Date()) -> Date {
        calendar.date(byAdding: .month, value: months, to: date) ?? date
    }
}

import Foundation

enum AvailabilityParserError: Error, Equatable {
    case invalidJSON
    case emptyPayload
}

enum AvailabilityParser {
    static func parse(data: Data) throws -> [DayAvailability] {
        let object = try JSONSerialization.jsonObject(with: data)
        return try parse(object: object)
    }

    static func parse(json: String) throws -> [DayAvailability] {
        guard let data = json.data(using: .utf8) else { throw AvailabilityParserError.invalidJSON }
        return try parse(data: data)
    }

    static func parse(object: Any) throws -> [DayAvailability] {
        if let array = object as? [Any] {
            if array.isEmpty { throw AvailabilityParserError.emptyPayload }
            if let first = array.first as? [String: Any], first["calendar-availabilities"] != nil || first["availabilities"] != nil {
                return merge(array.flatMap { (try? parse(object: $0)) ?? [] })
            }
            let days = array.compactMap { parseCalendarDay($0) }
            if !days.isEmpty { return merge(days) }
            let slotDays = daysFromSlotRows(array)
            if !slotDays.isEmpty { return slotDays }
            throw AvailabilityParserError.emptyPayload
        }

        guard let dict = object as? [String: Any] else {
            throw AvailabilityParserError.invalidJSON
        }

        if let calendar = dict["calendar-availabilities"] as? [Any] {
            let days = calendar.compactMap { parseCalendarDay($0) }
            if !days.isEmpty { return merge(days) }
        }

        if let availabilities = dict["availabilities"] as? [Any] {
            let slotDays = daysFromSlotRows(availabilities)
            if !slotDays.isEmpty { return slotDays }
            let calendarDays = availabilities.compactMap { parseCalendarDay($0) }
            if !calendarDays.isEmpty { return merge(calendarDays) }
        }

        if let nested = dict["data"] {
            return try parse(object: nested)
        }

        if let day = parseCalendarDay(dict) {
            return [day]
        }

        throw AvailabilityParserError.emptyPayload
    }

    static func parsePublicCalendar(data: Data) throws -> [DayAvailability] {
        try parse(data: data)
    }

    private static func parseCalendarDay(_ value: Any) -> DayAvailability? {
        guard let dict = value as? [String: Any], let date = string(dict["date"]) else {
            return nil
        }

        var parks: [String: ParkDayStatus] = [:]
        if let facilities = dict["facilities"] as? [Any] {
            for facility in facilities {
                guard let facilityDict = facility as? [String: Any] else { continue }
                let parkId = string(facilityDict["facilityName"])
                    ?? string(facilityDict["facilityId"])
                    ?? string(facilityDict["parkId"])
                guard let parkId else { continue }
                let blocked = bool(facilityDict["blocked"]) || reasonIsBlocked(facilityDict["unavailableReason"])
                parks[parkId] = ParkDayStatus(
                    parkId: parkId,
                    available: bool(facilityDict["available"]) && !blocked,
                    blocked: blocked,
                    fullyBooked: bool(facilityDict["fullyBooked"])
                )
            }
        }

        if parks.isEmpty, let parkList = dict["parks"] as? [String] {
            for parkId in parkList {
                parks[parkId] = ParkDayStatus(parkId: parkId, available: true, blocked: false, fullyBooked: false)
            }
        }

        if parks.isEmpty {
            let availability = string(dict["availability"]) ?? ""
            let open = availability.contains("availability") && availability != "cms-key-no-availability" && availability != "none"
            if open {
                parks[ParkPreference.disneylandPark.rawValue] = ParkDayStatus(
                    parkId: ParkPreference.disneylandPark.rawValue,
                    available: availability == "cms-key-all-availability" || availability == "full" || availability == "partial",
                    blocked: false,
                    fullyBooked: false
                )
                parks[ParkPreference.californiaAdventure.rawValue] = ParkDayStatus(
                    parkId: ParkPreference.californiaAdventure.rawValue,
                    available: availability == "cms-key-all-availability" || availability == "full" || availability == "partial",
                    blocked: false,
                    fullyBooked: false
                )
            }
        }

        return DayAvailability(date: date, parks: parks)
    }

    private static func daysFromSlotRows(_ rows: [Any]) -> [DayAvailability] {
        var grouped: [String: [String: ParkDayStatus]] = [:]
        for row in rows {
            guard let dict = row as? [String: Any], let date = string(dict["date"]) else { continue }
            let parkId = string(dict["facilityId"]) ?? string(dict["facilityName"]) ?? string(dict["parkId"])
            guard let parkId else { continue }

            var available = bool(dict["available"])
            var blocked = bool(dict["blocked"])
            var fullyBooked = bool(dict["fullyBooked"])

            if let slots = dict["slots"] as? [Any] {
                let slotDicts = slots.compactMap { $0 as? [String: Any] }
                if !slotDicts.isEmpty {
                    available = slotDicts.contains { slot in
                        bool(slot["available"]) && !bool(slot["blocked"]) && !reasonIsBlocked(slot["unavailableReason"])
                    }
                    blocked = slotDicts.allSatisfy { bool($0["blocked"]) || reasonIsBlocked($0["unavailableReason"]) }
                    fullyBooked = !available && !blocked
                }
            }

            grouped[date, default: [:]][parkId] = ParkDayStatus(
                parkId: parkId,
                available: available,
                blocked: blocked,
                fullyBooked: fullyBooked
            )
        }

        return grouped.keys.sorted().map { date in
            DayAvailability(date: date, parks: grouped[date] ?? [:])
        }
    }

    private static func merge(_ days: [DayAvailability]) -> [DayAvailability] {
        var map: [String: DayAvailability] = [:]
        for day in days {
            if var existing = map[day.date] {
                for (parkId, status) in day.parks {
                    existing.parks[parkId] = status
                }
                map[day.date] = existing
            } else {
                map[day.date] = day
            }
        }
        return map.keys.sorted().compactMap { map[$0] }
    }

    private static func string(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func reasonIsBlocked(_ value: Any?) -> Bool {
        guard let reason = string(value)?.uppercased() else { return false }
        return reason.contains("BLOCK") || reason.contains("BLACKOUT") || reason == "NOT_AVAILABLE" || reason == "RESERVATIONS_NOT_AVAILABLE"
    }

    private static func bool(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            return ["true", "1", "yes", "available"].contains(string.lowercased())
        }
        return false
    }
}

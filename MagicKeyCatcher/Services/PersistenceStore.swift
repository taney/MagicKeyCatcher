import Foundation

final class PersistenceStore {
    static let shared = PersistenceStore()

    private let defaults: UserDefaults
    private let settingsKey = "mkc.settings.v2"
    private let watchlistKey = "mkc.watchlist.v2"
    private let passesKey = "mkc.passes.v2"
    private let lastCheckKey = "mkc.lastcheck.v2"
    private let calendarCacheKey = "mkc.calendar.cache.v2"
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadSettings() -> AppSettings {
        guard let data = defaults.data(forKey: settingsKey),
              let settings = try? decoder.decode(AppSettings.self, from: data) else {
            return .default
        }
        return settings
    }

    func saveSettings(_ settings: AppSettings) {
        if let data = try? encoder.encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
    }

    func loadWatchlist() -> [WatchlistItem] {
        guard let data = defaults.data(forKey: watchlistKey),
              let items = try? decoder.decode([WatchlistItem].self, from: data) else {
            return []
        }
        return items
    }

    func saveWatchlist(_ items: [WatchlistItem]) {
        if let data = try? encoder.encode(items) {
            defaults.set(data, forKey: watchlistKey)
        }
    }

    func loadPasses() -> [MagicKeyPass] {
        guard let data = defaults.data(forKey: passesKey),
              let passes = try? decoder.decode([MagicKeyPass].self, from: data) else {
            return []
        }
        return passes
    }

    func savePasses(_ passes: [MagicKeyPass]) {
        if let data = try? encoder.encode(passes) {
            defaults.set(data, forKey: passesKey)
        }
    }

    func loadLastCheck() -> LastCheckRecord? {
        guard let data = defaults.data(forKey: lastCheckKey) else { return nil }
        return try? decoder.decode(LastCheckRecord.self, from: data)
    }

    func saveLastCheck(_ record: LastCheckRecord) {
        if let data = try? encoder.encode(record) {
            defaults.set(data, forKey: lastCheckKey)
        }
    }

    func clearLastCheck() {
        defaults.removeObject(forKey: lastCheckKey)
    }

    func loadCalendarCache(productType: String) -> [DayAvailability]? {
        guard let data = defaults.data(forKey: calendarCacheKey),
              let cache = try? decoder.decode(CalendarCacheRecord.self, from: data),
              cache.productType == productType else {
            return nil
        }
        return cache.days
    }

    func saveCalendarCache(productType: String, days: [DayAvailability]) {
        let record = CalendarCacheRecord(productType: productType, savedAt: Date(), days: days)
        if let data = try? encoder.encode(record) {
            defaults.set(data, forKey: calendarCacheKey)
        }
    }
}

struct CalendarCacheRecord: Codable, Equatable {
    var productType: String
    var savedAt: Date
    var days: [DayAvailability]
}

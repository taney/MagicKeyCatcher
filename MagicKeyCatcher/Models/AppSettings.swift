import Foundation
import SwiftUI

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum RefreshInterval: Int, Codable, CaseIterable, Identifiable {
    case thirtySeconds = 30
    case sixtySeconds = 60
    case twoMinutes = 120
    case fiveMinutes = 300

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .thirtySeconds: return "30 seconds"
        case .sixtySeconds: return "60 seconds"
        case .twoMinutes: return "2 minutes"
        case .fiveMinutes: return "5 minutes"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var refreshInterval: RefreshInterval
    var jitterSeconds: Int
    var appearance: AppearanceMode
    var companionWatcherURL: String
    var allowPublicCalendarPreview: Bool
    var selectAllPasses: Bool
    var selectedVisualIds: [String]
    var defaultParkPreference: ParkPreference
    var notificationsEnabled: Bool
    var publicCalendarProductType: String

    static let `default` = AppSettings(
        refreshInterval: .sixtySeconds,
        jitterSeconds: 8,
        appearance: .system,
        companionWatcherURL: "",
        allowPublicCalendarPreview: true,
        selectAllPasses: true,
        selectedVisualIds: [],
        defaultParkPreference: .either,
        notificationsEnabled: true,
        publicCalendarProductType: "inspire-key-pass"
    )

    var sanitizedCompanionURL: URL? {
        let trimmed = companionWatcherURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        guard scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

enum AppVersion {
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.5"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    static var label: String {
        "v\(marketing) (\(build))"
    }
}

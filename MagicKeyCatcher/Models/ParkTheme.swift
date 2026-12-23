import SwiftUI

enum ParkTheme: String, CaseIterable, Identifiable {
    case castleNight
    case fantasyland
    case tomorrowland
    case hauntedMansion
    case mainStreetClassic

    static let storageKey = "mkc.parkTheme"
    static let `default` = ParkTheme.castleNight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .castleNight: return "Castle Night"
        case .fantasyland: return "Fantasyland"
        case .tomorrowland: return "Tomorrowland"
        case .hauntedMansion: return "Haunted Mansion"
        case .mainStreetClassic: return "Main Street Classic"
        }
    }

    var accent: Color {
        switch self {
        case .castleNight: return Color(red: 0.145, green: 0.388, blue: 0.922)
        case .fantasyland: return Color(red: 0.925, green: 0.455, blue: 0.655)
        case .tomorrowland: return Color(red: 0.133, green: 0.827, blue: 0.933)
        case .hauntedMansion: return Color(red: 0.545, green: 0.361, blue: 0.965)
        case .mainStreetClassic: return Color(red: 0.725, green: 0.110, blue: 0.180)
        }
    }

    var accentSoft: Color {
        switch self {
        case .castleNight: return Color(red: 0.231, green: 0.510, blue: 0.965)
        case .fantasyland: return Color(red: 0.620, green: 0.655, blue: 0.965)
        case .tomorrowland: return Color(red: 0.220, green: 0.420, blue: 0.780)
        case .hauntedMansion: return Color(red: 0.176, green: 0.710, blue: 0.675)
        case .mainStreetClassic: return Color(red: 0.145, green: 0.220, blue: 0.490)
        }
    }

    var available: Color { Color(red: 0.063, green: 0.725, blue: 0.506) }
    var soldOut: Color { Color(red: 0.886, green: 0.294, blue: 0.416) }
    var blockedOut: Color { Color(red: 0.420, green: 0.455, blue: 0.510) }

    var surface: Color {
        switch self {
        case .castleNight: return Color(red: 0.090, green: 0.110, blue: 0.220)
        case .fantasyland: return Color(red: 0.180, green: 0.120, blue: 0.220)
        case .tomorrowland: return Color(red: 0.040, green: 0.070, blue: 0.140)
        case .hauntedMansion: return Color(red: 0.090, green: 0.060, blue: 0.140)
        case .mainStreetClassic: return Color(red: 0.080, green: 0.100, blue: 0.180)
        }
    }

    static func stored(in defaults: UserDefaults = .standard) -> ParkTheme {
        guard let raw = defaults.string(forKey: storageKey), let theme = ParkTheme(rawValue: raw) else {
            return .default
        }
        return theme
    }

    func persist(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }
}

private struct ParkThemeKey: EnvironmentKey {
    static let defaultValue = ParkTheme.castleNight
}

extension EnvironmentValues {
    var parkTheme: ParkTheme {
        get { self[ParkThemeKey.self] }
        set { self[ParkThemeKey.self] = newValue }
    }
}

import Foundation

struct MagicKeyPass: Identifiable, Codable, Hashable {
    var visualId: String
    var sku: String
    var displayName: String
    var passType: String
    var isSelected: Bool

    var id: String { visualId }

    var subtitle: String {
        var parts: [String] = []
        if !passType.isEmpty { parts.append(passType) }
        if !sku.isEmpty { parts.append("SKU \(sku)") }
        if visualId.count > 4 {
            parts.append("••••\(visualId.suffix(4))")
        }
        return parts.joined(separator: " · ")
    }
}

struct DetectedParty: Equatable {
    var signedIn: Bool
    var loginRequired: Bool
    var passes: [MagicKeyPass]
    var pageURL: String
}

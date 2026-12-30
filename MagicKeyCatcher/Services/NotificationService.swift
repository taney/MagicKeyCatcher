import Foundation
import UserNotifications

final class NotificationService {
    static let shared = NotificationService()

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func notifyVerifiedAvailability(date: String, park: ParkPreference, passCount: Int) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Verified Magic Key availability"
        content.body = "\(ParkCalendar.displayString(for: date)) is open for all \(passCount) selected pass\(passCount == 1 ? "" : "es") · \(park.displayName)."
        content.sound = .default
        content.userInfo = ["date": date, "park": park.rawValue]
        let request = UNNotificationRequest(
            identifier: "mkc.verified.\(date).\(park.rawValue)",
            content: content,
            trigger: nil
        )
        try await UNUserNotificationCenter.current().add(request)
    }
}

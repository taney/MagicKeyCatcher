import Foundation

enum AsyncTimeout {
    struct TimedOut: LocalizedError, Equatable {
        var label: String
        var seconds: TimeInterval

        var errorDescription: String? {
            "\(label) timed out after \(Int(seconds))s"
        }
    }

    static func run<T>(
        seconds: TimeInterval,
        label: String,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        // Do not use a task group here. Callers such as AppModel and the unit
        // tests run on the main actor; a group child that hops back to that
        // actor deadlocks while the parent waits, which hung CI until the job
        // timeout cancelled the run.
        try await withCheckedThrowingContinuation { continuation in
            let gate = TimeoutGate()
            let work = Task {
                do {
                    let value = try await operation()
                    if gate.claim() {
                        continuation.resume(returning: value)
                    }
                } catch {
                    if gate.claim() {
                        continuation.resume(throwing: error)
                    }
                }
            }
            // Detached so a blocked main actor cannot delay the timeout itself.
            Task.detached {
                let nanos = UInt64(max(seconds, 0.1) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                // Claim the timeout before cancelling the work. Cancelling first
                // lets the work resume the caller with CancellationError.
                if gate.claim() {
                    continuation.resume(throwing: TimedOut(label: label, seconds: seconds))
                    work.cancel()
                }
            }
        }
    }
}

private final class TimeoutGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

enum CheckTimeouts {
    static let documentLoad: TimeInterval = 12
    static let javaScript: TimeInterval = 20
    static let networkRequest: TimeInterval = 20
    static let networkResource: TimeInterval = 30
    static let wholeCheck: TimeInterval = 45
    static let calendarFetch: TimeInterval = 25
}

enum TokenSource: String, Equatable {
    case sessionCookie = "session-cookie"
    case oneID = "oneid"
    case clientToken = "client-token"
    case override = "override"
    case none = "none"
}

struct AvailabilityDiagnostic: Equatable {
    var endpoint: String
    var status: Int
    var tokenSource: TokenSource
    var date: String?
    var path: String = ""
    var errorName: String = ""
    var responseBytes: Int = 0
    var origin: String = ""

    func redactedLogLine(appVersion: String, build: String) -> String {
        let day = date ?? "n/a"
        let pathText = path.isEmpty ? "n/a" : path
        let errorText = errorName.isEmpty ? "none" : errorName
        let originText = origin.isEmpty ? "n/a" : origin
        return "Availability diagnostic · endpoint \(endpoint) · path \(pathText) · HTTP \(status) · error \(errorText) · bytes \(responseBytes) · origin \(originText) · tokenSource \(tokenSource.rawValue) · app \(appVersion) (\(build)) · date \(day)"
    }
}

enum VerifiedAvailabilityGate {
    /// A date is verified only after a real 2xx body that names Disneyland or California Adventure.
    static func accepts(status: Int, days: [DayAvailability]) -> Bool {
        guard (200..<300).contains(status), !days.isEmpty else { return false }
        return days.contains { day in
            day.parks[ParkPreference.disneylandPark.rawValue] != nil
                || day.parks[ParkPreference.californiaAdventure.rawValue] != nil
        }
    }
}

struct LastCheckRecord: Codable, Equatable {
    var checkedAt: Date?
    var outcome: String
    var detail: String?
    var statusMessage: String
    var pollDetail: String
    var snapshot: AvailabilitySnapshot?
}

enum PartyAvailability {
    /// Builds one calendar per selected pass from a party-level Disney response.
    /// The signed-in availability request asks for the whole party together, so
    /// every selected pass shares the parks Disney returned for that reservation.
    static func calendars(from days: [DayAvailability], passes: [MagicKeyPass]) -> [PassCalendar] {
        let map = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
        return passes.map { pass in
            PassCalendar(visualId: pass.visualId, sku: pass.sku, days: map)
        }
    }

    static func coversSelection(_ calendars: [PassCalendar], selectedVisualIds: [String]) -> Bool {
        guard !selectedVisualIds.isEmpty else { return false }
        let ids = Set(calendars.map(\.visualId))
        return selectedVisualIds.allSatisfy { ids.contains($0) }
    }
}

enum SessionSelection {
    static func restoredSelection(
        visualId: String,
        selectAllPasses: Bool,
        selectedVisualIds: [String]
    ) -> Bool {
        if selectAllPasses { return true }
        return selectedVisualIds.contains(visualId)
    }
}

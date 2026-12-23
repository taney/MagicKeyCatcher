import Foundation

struct ActivityLogEntry: Codable, Equatable, Identifiable {
    var id: UUID
    var timestamp: Date
    var message: String

    init(id: UUID = UUID(), timestamp: Date = Date(), message: String) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
    }

    var line: String {
        "\(ActivityLog.timeFormatter.string(from: timestamp)) \(message)"
    }
}

@MainActor
final class ActivityLog: ObservableObject {
    static let shared = ActivityLog()
    static let capacity = 400

    @Published private(set) var entries: [ActivityLogEntry] = []
    @Published var verboseEnabled: Bool {
        didSet { defaults.set(verboseEnabled, forKey: verboseKey) }
    }

    private let defaults: UserDefaults
    private let storageKey = "mkc.activitylog.v1"
    private let verboseKey = "mkc.activitylog.verbose"
    private let persistQueue = DispatchQueue(label: "co.taney.magickeycatcher.activitylog")
    private var persistWorkItem: DispatchWorkItem?

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = ParkCalendar.calendar
        formatter.timeZone = ParkCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: verboseKey) == nil {
            verboseEnabled = true
        } else {
            verboseEnabled = defaults.bool(forKey: verboseKey)
        }
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([ActivityLogEntry].self, from: data) {
            entries = Array(saved.suffix(Self.capacity))
        }
    }

    func record(_ message: String, verbose: Bool = false) {
        if verbose && !verboseEnabled { return }
        let entry = ActivityLogEntry(message: LogRedactor.redact(message))
        entries.append(entry)
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
        persist()
    }

    func clear() {
        entries = []
        persist()
    }

    var exportedText: String {
        entries.map(\.line).joined(separator: "\n")
    }

    private func persist() {
        persistWorkItem?.cancel()
        let snapshot = entries
        let key = storageKey
        let defaults = defaults
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) {
                defaults.set(data, forKey: key)
            }
        }
        persistWorkItem = work
        persistQueue.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

enum LogRedactor {
    static func redact(_ text: String) -> String {
        var redacted = text
        let patterns = [
            #"(?i)bearer\s+[A-Za-z0-9._\-]+"#,
            #"(?i)(cookie|set-cookie|authorization|access_token|refresh_token|password|pep_oauth_token)\s*[:=]\s*.+"#,
            #"(?i)(SWID|TPR-DLR)=[^;\s]+"#
        ]
        for pattern in patterns {
            redacted = redacted.replacingOccurrences(of: pattern, with: "<redacted>", options: .regularExpression)
        }
        return redacted
    }
}

enum PollSchedule {
    static func allowsPoll(lastStarted: Date?, interval: TimeInterval, now: Date) -> Bool {
        guard let lastStarted else { return true }
        return now.timeIntervalSince(lastStarted) >= interval
    }
}

enum PollStatusFormatter {
    static func line(
        checking: Bool,
        dateCount: Int,
        verified: Bool,
        passCount: Int,
        lastCheck: Date?,
        nextPoll: Date?,
        now: Date,
        detail: String?
    ) -> String {
        let mode = verified ? "Verified (\(passCount) passes)" : (detail ?? "Unverified")
        if checking {
            return "Checking \(dateCount) date\(dateCount == 1 ? "" : "s") (\(verified ? "Verified · \(passCount) passes" : mode))…"
        }
        let last = lastCheck.map { "Last check \(clock.string(from: $0))" } ?? "Last check —"
        let next: String
        if let nextPoll {
            let seconds = max(0, Int(nextPoll.timeIntervalSince(now).rounded()))
            next = "Next in \(seconds)s"
        } else {
            next = "Next —"
        }
        return "Idle · \(last) · \(next) · \(mode)"
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = ParkCalendar.calendar
        formatter.timeZone = ParkCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        return formatter
    }()
}

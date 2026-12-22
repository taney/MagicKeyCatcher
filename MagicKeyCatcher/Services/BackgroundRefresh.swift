import BackgroundTasks
import Foundation

enum BackgroundRefresh {
    static let identifier = "co.taney.magickeycatcher.refresh"

    static func register(handler: @escaping () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            schedule()
            let refreshTask = task as? BGAppRefreshTask
            let work = Task {
                await handler()
                refreshTask?.setTaskCompleted(success: true)
            }
            refreshTask?.expirationHandler = {
                work.cancel()
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

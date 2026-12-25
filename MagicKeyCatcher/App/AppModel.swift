import Combine
import Foundation
import SwiftUI
import UIKit

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case calendar
    case passes
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Watch"
        case .calendar: return "Calendar"
        case .passes: return "Passes"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "bell.badge"
        case .calendar: return "calendar"
        case .passes: return "person.2.crop.square.stack"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var watchlist: [WatchlistItem]
    @Published var passes: [MagicKeyPass]
    @Published var snapshot: AvailabilitySnapshot?
    @Published var publicPreview: [DateAvailabilityResult] = []
    @Published var calendarDays: [DayAvailability] = []
    @Published var calendarError: String?
    @Published var isLoadingCalendar = false
    @Published var parkTheme: ParkTheme = ParkTheme.stored()
    private var calendarCacheKey: String?
    @Published var isRefreshing = false
    @Published var statusMessage = "Sign in to verify pass availability."
    @Published var lastCheckAt: Date?
    @Published var nextPollAt: Date?
    @Published var pollDetail = "Waiting for first check"
    @Published var selectedSection: AppSection = .home
    @Published var selectedDate: String?
    @Published var bookingDate: String?
    @Published var companionStatus: String?
    @Published var isBrowserPresented = false
    @Published var isDetectingPasses = false
    @Published var detectPassesMessage: String?
    /// Bumped on every request to open the Disney browser so the presenter retries.
    @Published var browserPresentationRequest = 0
    /// Short confirmation shown under Watch Today (added / already watched).
    @Published var watchTodayMessage: String?
    /// Outcome of the most recent availability check, shown in the status card and banner.
    @Published var lastCheckOutcome: CheckOutcome = .notChecked
    @Published var lastCheckDetail: String?
    @Published var isClearingSession = false
    @Published var sessionResetMessage: String?
    private var browserGate = BrowserPresentationGate()

    let session: DisneySessionController
    let activityLog: ActivityLog
    private let store: PersistenceStore
    private var pollTask: Task<Void, Never>?
    private var lastPollStartedAt: Date?
    private var started = false
    private var cancellables = Set<AnyCancellable>()

    init(store: PersistenceStore = .shared, liveSession: Bool = true, activityLog: ActivityLog? = nil) {
        self.store = store
        self.activityLog = activityLog ?? ActivityLog.shared
        self.session = DisneySessionController(liveWebViews: liveSession)
        self.settings = store.loadSettings()
        let loadedWatchlist = store.loadWatchlist()
        self.watchlist = WatchlistPruner.prune(loadedWatchlist)
        let loadedPasses = store.loadPasses()
        self.passes = PassCaptureParser.deduplicated(loadedPasses)
        if self.passes.count != loadedPasses.count {
            store.savePasses(self.passes)
        }
        if self.watchlist.count != loadedWatchlist.count {
            store.saveWatchlist(self.watchlist)
        }
        session.$detectedPasses
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.mergeDetectedPasses()
                }
            }
            .store(in: &cancellables)
        session.$isSignedIn
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func presentBrowser(bookingDate: String? = nil) {
        if let bookingDate {
            self.bookingDate = bookingDate
        }
        session.setBrowserVisible(true)
        session.ensureBrowserReady()
        browserGate.present()
        isBrowserPresented = true
        browserPresentationRequest += 1
    }

    /// Opens the Disney session browser so the user can inspect the session or sign in again.
    func openDisneySession() {
        presentBrowser()
    }

    func dismissBrowserFromUser() {
        browserGate.userDidClose()
        isBrowserPresented = false
        session.setBrowserVisible(false)
    }

    func noteBrowserNavigation(url: String?) {
        browserGate.noteNavigation(url: url)
        session.noteNavigation(url: url)
    }

    func noteBrowserCaptureOrRefresh() {
        browserGate.noteCaptureOrRefresh()
    }

    func handleBrowserDismissedByUser() {
        let shouldRestore = browserGate.presentationEnded()
        if shouldRestore {
            session.setBrowserVisible(true)
            isBrowserPresented = true
            return
        }
        bookingDate = nil
        session.setBrowserVisible(false)
        isBrowserPresented = false
        Task {
            await session.captureVisibleBrowserState()
            mergeDetectedPasses()
            await refresh(reason: "browser-dismissed")
        }
    }

    var selectedPasses: [MagicKeyPass] {
        let selected = passes.filter(\.isSelected)
        return selected.isEmpty ? passes : selected
    }

    /// One session flag for Passes, Watch, Calendar, and the poller.
    /// A stored Magic Key party counts as an active session unless Disney's login page is confirmed.
    var hasActiveDisneySession: Bool {
        if session.loginRequired && passes.isEmpty && session.detectedPasses.isEmpty {
            return false
        }
        return session.isSignedIn || !passes.isEmpty || !session.detectedPasses.isEmpty
    }

    var needsSignIn: Bool {
        !hasActiveDisneySession
    }

    var needsPassSync: Bool {
        hasActiveDisneySession && selectedPasses.isEmpty
    }

    var sessionActiveLabel: String {
        hasActiveDisneySession ? "Session active" : "Sign In"
    }

    func monitorLine(now: Date = Date()) -> String {
        PollStatusFormatter.line(
            checking: isRefreshing,
            dateCount: watchlist.count,
            verified: lastCheckOutcome == .verified,
            passCount: selectedPasses.count,
            lastCheck: lastCheckAt,
            nextPoll: nextPollAt,
            now: now,
            detail: lastCheckOutcome == .failed ? "Check failed · Public Calendar fallback" : pollDetail
        )
    }

    func detectPasses() async {
        guard !isDetectingPasses else { return }
        isDetectingPasses = true
        detectPassesMessage = "Looking for Magic Key passes…"
        defer { isDetectingPasses = false }

        await session.refreshPartyDetection()
        mergeDetectedPasses()

        let expired = PassCaptureParser.sessionIsExpired(
            loginPageVisible: session.loginRequired && passes.isEmpty,
            webViewShowsSignedInParty: session.isSignedIn || !passes.isEmpty,
            httpStatus: nil
        )
        if expired {
            detectPassesMessage = "Disney session expired. Sign in again to sync passes."
            presentBrowser()
        } else if passes.isEmpty {
            detectPassesMessage = "Signed in, but no Magic Key passes were found yet. \(session.captureDiagnostics)"
        } else {
            detectPassesMessage = "Found \(passes.count) pass\(passes.count == 1 ? "" : "es")."
        }
    }

    func finishBrowserSession() async {
        await session.captureVisibleBrowserState()
        mergeDetectedPasses()
        dismissBrowserFromUser()
    }

    func useDetectedPasses() {
        mergeDetectedPasses()
        if !passes.isEmpty {
            detectPassesMessage = "Using \(selectedPasses.count) pass\(selectedPasses.count == 1 ? "" : "es")."
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        session.prepareSession()
        BackgroundRefresh.register { [weak self] in
            await self?.refresh(reason: "background")
        }
        BackgroundRefresh.schedule()
        await NotificationService.shared.requestAuthorization()
        await session.refreshPartyDetection()
        mergeDetectedPasses()
        await refresh(reason: "launch")
        startForegroundPolling()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            startForegroundPolling()
            Task { await refresh(reason: "foreground") }
        case .background:
            pollTask?.cancel()
            BackgroundRefresh.schedule()
        default:
            break
        }
    }

    var calendarProductType: String {
        if let passType = selectedPasses.first?.passType,
           let mapped = CalendarAvailability.productType(from: passType) {
            return mapped
        }
        return settings.publicCalendarProductType
    }

    func selectTheme(_ theme: ParkTheme) {
        parkTheme = theme
        theme.persist()
    }

    func calendarDay(for date: String) -> DayAvailability? {
        calendarDays.first { $0.date == date }
    }

    func loadCalendar(force: Bool = false) async {
        let key = calendarProductType
        if !force, calendarCacheKey == key, !calendarDays.isEmpty { return }
        guard !isLoadingCalendar else { return }
        isLoadingCalendar = true
        calendarError = nil
        defer { isLoadingCalendar = false }
        do {
            let days = try await PublicCalendarClient.shared.fetch(productType: key, months: 6)
            calendarDays = days
            calendarCacheKey = key
            publicPreview = AvailabilityIntersection.publicPreview(days: days, preference: settings.defaultParkPreference)
            activityLog.record("Calendar loaded \(days.count) days for \(key)", verbose: true)
        } catch {
            calendarError = error.localizedDescription
            activityLog.record("Calendar fetch failed · \(error.localizedDescription)")
        }
    }

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        store.saveSettings(settings)
        startForegroundPolling()
    }

    func persistPasses() {
        store.savePasses(passes)
        var ids = selectedPasses.map(\.visualId)
        settings.selectedVisualIds = ids
        settings.selectAllPasses = passes.allSatisfy(\.isSelected)
        store.saveSettings(settings)
    }

    func mergeDetectedPasses() {
        let collapsedStored = PassCaptureParser.deduplicated(passes)
        if collapsedStored != passes {
            passes = collapsedStored
            persistPasses()
        }
        let detected = PassCaptureParser.deduplicated(session.detectedPasses)
        guard !detected.isEmpty else { return }
        var merged: [MagicKeyPass] = []
        for pass in detected {
            if var existing = passes.first(where: { $0.visualId == pass.visualId }) {
                existing.sku = pass.sku.isEmpty ? existing.sku : pass.sku
                existing.displayName = pass.displayName.isEmpty ? existing.displayName : pass.displayName
                existing.passType = pass.passType.isEmpty ? existing.passType : pass.passType
                if settings.selectAllPasses { existing.isSelected = true }
                merged.append(existing)
            } else {
                var copy = pass
                copy.isSelected = settings.selectAllPasses || settings.selectedVisualIds.contains(pass.visualId) || settings.selectedVisualIds.isEmpty
                merged.append(copy)
            }
        }
        guard merged != passes else { return }
        passes = merged
        persistPasses()
        activityLog.record("Pass scan stored \(passes.count) passes", verbose: true)
    }

    func setPassSelected(_ visualId: String, isSelected: Bool) {
        guard let index = passes.firstIndex(where: { $0.visualId == visualId }) else { return }
        passes[index].isSelected = isSelected
        persistPasses()
    }

    func selectAllPasses(_ selected: Bool) {
        for index in passes.indices {
            passes[index].isSelected = selected
        }
        settings.selectAllPasses = selected
        persistPasses()
    }

    func watchToday() {
        let today = ParkCalendar.todayString()
        let park = settings.defaultParkPreference
        let label = ParkCalendar.displayString(for: today)
        if watchlist.contains(where: { $0.date == today && $0.parkPreference == park }) {
            selectedDate = today
            watchTodayMessage = "Today (\(label), \(park.displayName)) is already on your watchlist. Checking now…"
        } else {
            addWatch(date: today, park: park)
            watchTodayMessage = "Added today, \(label) (\(park.displayName)). Checking now…"
        }
        activityLog.record("Watch Today · \(today) · \(park.displayName)")
        Task {
            await checkNow(reason: "watch-today")
            if let detail = lastCheckDetail {
                watchTodayMessage = (watchTodayMessage ?? "").replacingOccurrences(of: "Checking now…", with: detail)
            }
        }
    }

    func addWatch(date: String, park: ParkPreference) {
        if watchlist.contains(where: { $0.date == date && $0.parkPreference == park }) {
            selectedDate = date
            return
        }
        watchlist.append(WatchlistItem(date: date, parkPreference: park))
        watchlist.sort { $0.date < $1.date }
        store.saveWatchlist(watchlist)
        selectedDate = date
    }

    func removeWatch(_ item: WatchlistItem) {
        watchlist.removeAll { $0.id == item.id }
        store.saveWatchlist(watchlist)
    }

    func result(for date: String, park: ParkPreference) -> DateAvailabilityResult? {
        if let verified = snapshot?.resultsByDate[date], verified.parkPreference == park {
            return verified
        }
        if let verified = snapshot?.resultsByDate.values.first(where: { $0.date == date && $0.parkPreference == park }) {
            return verified
        }
        return publicPreview.first(where: { $0.date == date && $0.parkPreference == park })
    }

    /// Runs an availability check immediately (Check Now, pull-to-refresh, Watch Today).
    /// Waits for any in-flight check, bypasses the poll interval, and restarts the countdown.
    func checkNow(reason: String) async {
        if isBrowserPresented && !DisneyBrowserModalPresenter.Coordinator.isBrowserOnScreen() {
            // The browser flag was left set although no sheet is on screen.
            activityLog.record("Cleared a stale Disney browser flag before \(reason)")
            isBrowserPresented = false
            session.setBrowserVisible(false)
        }
        var waited = 0
        while isRefreshing && waited < 300 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        await refresh(reason: reason, force: true)
        if session.liveWebViews {
            startForegroundPolling()
        } else {
            nextPollAt = Date().addingTimeInterval(TimeInterval(settings.refreshInterval.rawValue))
        }
    }

    func refresh(reason: String) async {
        await refresh(reason: reason, force: false)
    }

    private func refresh(reason: String, force: Bool) async {
        if isBrowserPresented && reason != "browser-dismissed", !DisneyBrowserModalPresenter.Coordinator.isBrowserOnScreen() {
            activityLog.record("Cleared a stale Disney browser flag before \(reason)", verbose: true)
            isBrowserPresented = false
            session.setBrowserVisible(false)
        }
        if isBrowserPresented && reason != "browser-dismissed" {
            noteBrowserCaptureOrRefresh()
            await session.captureVisibleBrowserState()
            mergeDetectedPasses()
            return
        }
        guard !isRefreshing else { return }
        if reason == "poll", !force, !PollSchedule.allowsPoll(
            lastStarted: lastPollStartedAt,
            interval: TimeInterval(settings.refreshInterval.rawValue),
            now: Date()
        ) {
            activityLog.record("Skipped poll · refresh interval has not elapsed", verbose: true)
            return
        }
        lastPollStartedAt = Date()
        isRefreshing = true
        defer { isRefreshing = false }

        pruneWatchlist()
        activityLog.record("Poll start · reason \(reason) · dates \(watchlist.count)")
        await session.refreshPartyDetection()
        mergeDetectedPasses()
        activityLog.record(
            "Session \(hasActiveDisneySession ? "active" : "signed out") · loginPage \(session.loginRequired) · passes \(selectedPasses.count) · \(selectedPasses.map(\.passType).filter { !$0.isEmpty }.joined(separator: ", "))",
            verbose: true
        )

        let start = ParkCalendar.todayString()
        let end = ParkCalendar.todayString(now: ParkCalendar.addingMonths(4))
        var publicDays: [DayAvailability] = []
        if session.liveWebViews && (settings.allowPublicCalendarPreview || needsSignIn) {
            publicDays = (try? await PublicCalendarClient.shared.fetch(productType: settings.publicCalendarProductType)) ?? []
            publicPreview = AvailabilityIntersection.publicPreview(days: publicDays, preference: settings.defaultParkPreference)
        }

        if needsSignIn {
            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .publicCalendarUnverified,
                signedIn: false,
                resultsByDate: [:],
                errorMessage: "Sign In Required for Verified Pass Availability"
            )
            statusMessage = "Sign In Required for Verified Pass Availability"
            pollDetail = "Public Calendar Fallback · Disney login required"
            recordOutcome(.signedOut, detail: "Disney sign-in required · showing public calendar (unverified)")
            activityLog.record("Check mode Public Calendar Fallback · Disney login required")
            await applyWatchlistResults(verified: false)
            finishPoll(reason: reason)
            return
        }

        if selectedPasses.isEmpty {
            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .publicCalendarUnverified,
                signedIn: true,
                resultsByDate: [:],
                errorMessage: "Signed in, but no Magic Key passes are synced yet."
            )
            statusMessage = "Signed in. Sync Magic Key passes to verify availability."
            pollDetail = "Public Calendar Fallback · no passes synced"
            recordOutcome(.noPasses, detail: "Signed in, but no passes synced · public calendar unverified")
            activityLog.record("Check mode Public Calendar Fallback · signed in but no passes synced")
            await applyWatchlistResults(verified: false)
            finishPoll(reason: reason)
            return
        }

        do {
            activityLog.record("Check mode Verified Pass Availability · \(selectedPasses.count) passes")
            let calendars = try await session.fetchSignedInAvailability(
                passes: selectedPasses,
                startDate: start,
                endDate: end
            )
            var resultsByDate: [String: DateAvailabilityResult] = [:]
            let preferences = Set(watchlist.map(\.parkPreference) + [settings.defaultParkPreference])
            for preference in preferences {
                let results = AvailabilityIntersection.intersect(
                    calendars: calendars,
                    selectedVisualIds: selectedPasses.map(\.visualId),
                    preference: preference,
                    publicDays: publicDays
                )
                for result in results {
                    resultsByDate["\(result.date)|\(preference.rawValue)"] = result
                    if preference == settings.defaultParkPreference {
                        resultsByDate[result.date] = result
                    }
                }
            }

            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .verifiedSignedIn,
                signedIn: true,
                resultsByDate: resultsByDate,
                errorMessage: nil
            )
            statusMessage = "Verified against \(selectedPasses.count) signed-in pass\(selectedPasses.count == 1 ? "" : "es")."
            pollDetail = "Verified (\(selectedPasses.count) passes)"
            recordOutcome(.verified, detail: "Verified against \(selectedPasses.count) signed-in pass\(selectedPasses.count == 1 ? "" : "es")")
            await applyWatchlistResults(verified: true)
            logWatchlistResults(verified: true)
            finishPoll(reason: reason)
        } catch {
            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .publicCalendarUnverified,
                signedIn: hasActiveDisneySession,
                resultsByDate: [:],
                errorMessage: AvailabilityCheckError.describe(error)
            )
            statusMessage = hasActiveDisneySession
                ? "Signed-in availability check failed. Public calendar remains unverified."
                : "Sign In Required for Verified Pass Availability"
            let failure = AvailabilityCheckError.describe(error)
            pollDetail = "Public Calendar Fallback · \(failure)"
            activityLog.record("Check mode Public Calendar Fallback · \(failure)")
            if AvailabilityCheckError.isAuthenticationFailure(error) {
                activityLog.record("Verified availability was rejected (authentication required). The party page can still look signed in while loginPage is false; Disney did not accept the availability request.")
            }
            recordOutcome(.failed, detail: failure)
            await applyWatchlistResults(verified: false)
            logWatchlistResults(verified: false)
            finishPoll(reason: reason)
        }
    }

    private func recordOutcome(_ outcome: CheckOutcome, detail: String) {
        lastCheckOutcome = outcome
        lastCheckDetail = detail
    }

    var lastCheckFailedAuthentication: Bool {
        guard lastCheckOutcome == .failed, let detail = lastCheckDetail else { return false }
        return detail.localizedCaseInsensitiveContains("authentication required")
            || detail.contains("HTTP 401") || detail.contains("HTTP 403")
            || detail.localizedCaseInsensitiveContains("login page")
    }

    /// Wipes Disney cookies and WebKit storage, forgets synced passes and the last
    /// error, reloads the hidden session page, and opens a fresh Disney sign-in.
    func clearSessionAndCookies(openSignIn: Bool = true) async {
        guard !isClearingSession else { return }
        isClearingSession = true
        defer { isClearingSession = false }
        activityLog.record("Clear Cookies & Reset Session requested")
        if isBrowserPresented {
            dismissBrowserFromUser()
            bookingDate = nil
        }
        await session.clearWebsiteDataAndReset()
        passes = []
        store.savePasses(passes)
        settings.selectedVisualIds = []
        settings.selectAllPasses = true
        store.saveSettings(settings)
        snapshot = nil
        detectPassesMessage = nil
        watchTodayMessage = nil
        lastCheckOutcome = .notChecked
        lastCheckDetail = nil
        statusMessage = "Disney session cleared. Sign in to verify pass availability."
        pollDetail = "Session cleared · sign in required"
        sessionResetMessage = "Cookies and session cleared. Sign in to Disney again."
        activityLog.record("Disney cookies, website data, synced passes, and last error cleared")
        if openSignIn {
            presentBrowser()
        }
    }

    private func pruneWatchlist(now: Date = Date()) {
        let pruned = WatchlistPruner.prune(watchlist, now: now)
        if pruned.count != watchlist.count {
            let removed = watchlist.filter { item in !pruned.contains(where: { $0.id == item.id }) }.map(\.date)
            watchlist = pruned
            store.saveWatchlist(watchlist)
            activityLog.record("Pruned past watch dates in Pacific Time: \(removed.joined(separator: ", "))")
        }
    }

    private func finishPoll(reason: String) {
        lastCheckAt = Date()
        activityLog.record("Poll end · reason \(reason) · \(pollDetail)")
    }

    private func logWatchlistResults(verified: Bool) {
        for item in watchlist {
            let result = snapshot?.resultsByDate["\(item.date)|\(item.parkPreference.rawValue)"] ?? snapshot?.resultsByDate[item.date]
            let label: String
            if verified, result?.verifiedAvailable == true {
                label = "Verified Available"
            } else if verified {
                label = "Unavailable"
            } else {
                label = "Public Calendar (Unverified)"
            }
            activityLog.record("\(item.date): \(label)", verbose: true)
        }
    }

    func pingCompanion() async {
        guard let url = settings.sanitizedCompanionURL else {
            companionStatus = settings.companionWatcherURL.isEmpty ? "No companion watcher configured." : "Enter a valid http(s) URL."
            return
        }
        companionStatus = await CompanionWatcherClient().ping(baseURL: url)
    }

    private func applyWatchlistResults(verified: Bool) async {
        let previous = watchlist
        for index in watchlist.indices {
            let item = watchlist[index]
            let key = "\(item.date)|\(item.parkPreference.rawValue)"
            let result = snapshot?.resultsByDate[key] ?? snapshot?.resultsByDate[item.date]
            watchlist[index].lastCheckedAt = Date()
            watchlist[index].lastSource = verified ? .verifiedSignedIn : .publicCalendarUnverified
            watchlist[index].lastVerifiedAvailable = verified && (result?.verifiedAvailable == true)
        }
        store.saveWatchlist(watchlist)

        guard verified, settings.notificationsEnabled else { return }
        for item in WatchlistMatcher.newlyVerified(previous: previous, updated: watchlist) {
            await NotificationService.shared.notifyVerifiedAvailability(
                date: item.date,
                park: item.parkPreference,
                passCount: selectedPasses.count
            )
        }
    }

    private func startForegroundPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let base = Double(self.settings.refreshInterval.rawValue)
                let jitter = Double.random(in: 0...Double(max(self.settings.jitterSeconds, 0)))
                let delay = base + jitter
                self.nextPollAt = Date().addingTimeInterval(delay)
                self.activityLog.record("Next poll scheduled in \(Int(delay))s", verbose: true)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
                await self.refresh(reason: "poll")
            }
        }
    }
}


enum CheckOutcome: String, Equatable {
    case notChecked
    case verified
    case failed
    case signedOut
    case noPasses
}

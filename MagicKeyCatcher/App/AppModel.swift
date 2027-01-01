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
    /// After reset, verified checks stay paused until a new Disney sign-in succeeds.
    @Published private(set) var awaitingSignInAfterReset = false
    private var quickBookDismissGeneration = 0
    private var browserGate = BrowserPresentationGate()

    let session: DisneySessionController
    let activityLog: ActivityLog
    private let store: PersistenceStore
    private var pollTask: Task<Void, Never>?
    private var pollLoopID = UUID()
    private var lastPollStartedAt: Date?
    private var started = false
    private var checkGeneration = 0
    private var pendingCalendarReload = false
    @Published private var availabilityAuthRejected = false
    private var cancellables = Set<AnyCancellable>()

    init(store: PersistenceStore = .shared, liveSession: Bool = true, activityLog: ActivityLog? = nil) {
        self.store = store
        self.activityLog = activityLog ?? ActivityLog.shared
        self.session = DisneySessionController(liveWebViews: liveSession)
        self.settings = store.loadSettings()
        let loadedWatchlist = store.loadWatchlist()
        let mergedWatchlist = WatchlistMerge.merged(WatchlistPruner.prune(loadedWatchlist))
        self.watchlist = mergedWatchlist
        let loadedPasses = store.loadPasses()
        self.passes = PassCaptureParser.deduplicated(loadedPasses)
        if self.passes.count != loadedPasses.count {
            store.savePasses(self.passes)
        }
        if mergedWatchlist.count != loadedWatchlist.count {
            store.saveWatchlist(mergedWatchlist)
        }
        restoreLastCheck()
        if let cached = store.loadCalendarCache(productType: calendarProductType) {
            calendarDays = cached
            calendarCacheKey = calendarProductType
            publicPreview = AvailabilityIntersection.publicPreview(days: cached, preference: settings.defaultParkPreference)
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
        session.diagnosticHandler = { [weak self] message in
            self?.activityLog.record(message)
        }
    }

    func noteCalendarFilter(_ preference: ParkPreference) {
        let sample = watchlist.first?.date ?? calendarDays.first?.date ?? "none"
        let verified = CalendarAvailability.verifiedResult(day: sample, park: preference, results: snapshot?.resultsByDate ?? [:])
        let parks = verified?.availableParks.joined(separator: ",") ?? "none"
        let label = verified.map { CalendarAvailability.label(for: Set($0.availableParks), preference: preference).rawValue } ?? "none"
        activityLog.record("Calendar filter · \(preference.shortName) · key \(sample)|\(preference.rawValue) · verified \(verified?.verifiedAvailable == true) · parks \(parks) · label \(label)")
    }

    func debugLogText() -> String {
        var lines = [
            "MagicKeyCatcher \(AppVersion.label)",
            "Last check · \(lastCheckDetail ?? "none")",
            "Poll · \(pollDetail)"
        ]
        if let diagnostic = session.lastAvailabilityDiagnostic ?? SignedInAvailabilityClient.shared.lastDiagnostic {
            lines.append(diagnostic.redactedLogLine(appVersion: AppVersion.marketing, build: AppVersion.build))
        }
        lines.append(activityLog.exportedText)
        return lines.joined(separator: "\n")
    }

    func presentBrowser(bookingDate: String? = nil) {
        self.bookingDate = bookingDate
        session.setBrowserVisible(true)
        session.ensureBrowserReady()
        browserGate.present()
        isBrowserPresented = true
        browserPresentationRequest += 1
    }

    /// Book is offered only for a fresh verified result on a day that is not blocked.
    func canOfferBook(date: String, park: ParkPreference, result: DateAvailabilityResult?) -> Bool {
        CalendarAvailability.canBook(
            date: date,
            day: calendarDay(for: date),
            preference: park,
            result: result
        )
    }

    /// Opens the Disney session browser so the user can inspect the session or sign in again.
    func openDisneySession() {
        presentBrowser()
    }

    func dismissBrowserFromUser() {
        browserGate.userDidClose()
        isBrowserPresented = false
        bookingDate = nil
        quickBookDismissGeneration += 1
        session.cancelQuickBook()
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
        session.cancelQuickBook()
        session.setBrowserVisible(false)
        isBrowserPresented = false
        preserveWatchlistAcrossBrowser()
        Task {
            await session.captureVisibleBrowserState()
            mergeDetectedPasses()
            preserveWatchlistAcrossBrowser()
            await refresh(reason: "browser-dismissed")
            preserveWatchlistAcrossBrowser()
        }
    }

    /// True while the Quick Book sheet that started this jump is still the one on screen.
    func quickBookStillPresented(generation: Int) -> Bool {
        isBrowserPresented && generation == quickBookDismissGeneration && bookingDate != nil
    }

    var currentQuickBookGeneration: Int { quickBookDismissGeneration }

    var selectedPasses: [MagicKeyPass] {
        passes.filter(\.isSelected)
    }

    /// Cookie/party presence. A 401 from the availability API is tracked separately
    /// so the UI does not keep saying Session active after Disney rejected the check.
    var hasActiveDisneySession: Bool {
        if awaitingSignInAfterReset { return false }
        if availabilityAuthRejected { return false }
        if session.loginRequired && passes.isEmpty && session.detectedPasses.isEmpty {
            return false
        }
        return session.isSignedIn || !passes.isEmpty || !session.detectedPasses.isEmpty
    }

    var needsSignIn: Bool {
        !hasActiveDisneySession
    }

    var needsPassSync: Bool {
        hasActiveDisneySession && passes.isEmpty
    }

    var needsPassSelection: Bool {
        hasActiveDisneySession && !passes.isEmpty && selectedPasses.isEmpty
    }

    var sessionActiveLabel: String {
        if availabilityAuthRejected { return "Session expired" }
        return hasActiveDisneySession ? "Session active" : "Sign In"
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
        preserveWatchlistAcrossBrowser()
        // Close first. A capture that finishes later must not reopen Quick Book.
        dismissBrowserFromUser()
        await session.captureVisibleBrowserState()
        mergeDetectedPasses()
        preserveWatchlistAcrossBrowser()
        await refresh(reason: "browser-dismissed")
        preserveWatchlistAcrossBrowser()
    }

    /// Keeps watched dates across the Disney sheet. A dismiss must not drop a
    /// future date, and an empty in-memory list is restored from disk.
    func preserveWatchlistAcrossBrowser() {
        if watchlist.isEmpty {
            let stored = WatchlistPruner.prune(store.loadWatchlist())
            if !stored.isEmpty {
                watchlist = stored
                activityLog.record("Restored \(stored.count) watchlist date\(stored.count == 1 ? "" : "s") after the Disney browser closed")
            }
        }
        store.saveWatchlist(watchlist)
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
            guard !isClearingSession else { return }
            guard !awaitingSignInAfterReset else { return }
            startForegroundPolling()
            Task { await refresh(reason: "foreground") }
        case .background:
            pollTask?.cancel()
            pollTask = nil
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
        if isLoadingCalendar {
            pendingCalendarReload = true
            return
        }
        isLoadingCalendar = true
        calendarError = nil
        if calendarDays.isEmpty, let cached = store.loadCalendarCache(productType: key) {
            calendarDays = cached
            calendarCacheKey = key
        }
        defer {
            isLoadingCalendar = false
            if pendingCalendarReload {
                pendingCalendarReload = false
                Task { await loadCalendar(force: true) }
            }
        }
        do {
            let days = try await AsyncTimeout.run(seconds: CheckTimeouts.calendarFetch, label: "Public calendar") {
                try await PublicCalendarClient.shared.fetch(productType: key, months: 6, force: force)
            }
            calendarDays = days
            calendarCacheKey = key
            store.saveCalendarCache(productType: key, days: days)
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
        restartForegroundPolling()
    }

    func persistPasses() {
        store.savePasses(passes)
        guard !passes.isEmpty else {
            store.saveSettings(settings)
            return
        }
        settings.selectedVisualIds = selectedPasses.map(\.visualId)
        settings.selectAllPasses = passes.allSatisfy(\.isSelected)
        store.saveSettings(settings)
    }

    func mergeDetectedPasses() {
        if awaitingSignInAfterReset {
            // A leftover page scan must not put the old party back after reset.
            // Accept passes only after the fresh sign-in sheet is open.
            guard isBrowserPresented, !session.detectedPasses.isEmpty else { return }
            awaitingSignInAfterReset = false
            activityLog.record("Reset · new Disney sign-in detected")
            if session.liveWebViews {
                restartForegroundPolling()
            }
        }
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
                copy.isSelected = SessionSelection.restoredSelection(
                    visualId: pass.visualId,
                    selectAllPasses: settings.selectAllPasses,
                    selectedVisualIds: settings.selectedVisualIds
                )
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
        invalidateResultsForSelectionChange()
    }

    func selectAllPasses(_ selected: Bool) {
        for index in passes.indices {
            passes[index].isSelected = selected
        }
        settings.selectAllPasses = selected
        persistPasses()
        invalidateResultsForSelectionChange()
    }

    private func invalidateResultsForSelectionChange() {
        checkGeneration += 1
        snapshot = nil
        lastCheckOutcome = .notChecked
        lastCheckDetail = nil
        pollDetail = selectedPasses.isEmpty ? "No passes selected" : "Pass selection changed · check again"
        statusMessage = selectedPasses.isEmpty
            ? "Select at least one Magic Key pass to verify availability."
            : "Pass selection changed. Check again to verify the current party."
        for index in watchlist.indices {
            watchlist[index].lastResultStale = watchlist[index].lastCheckedAt != nil
        }
        store.saveWatchlist(watchlist)
        persistLastCheck()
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
        if let index = watchlist.firstIndex(where: { $0.date == date }) {
            let existing = watchlist[index]
            selectedDate = date
            if existing.parkPreference == park {
                watchTodayMessage = "\(ParkCalendar.displayString(for: date)) is already watched for \(WatchlistMerge.label(preference: park, availableParks: existing.lastAvailableParks))."
                return
            }
            watchlist[index].parkPreference = .either
            store.saveWatchlist(watchlist)
            watchTodayMessage = "Updated the \(date) watch to one entry. DL and DCA stay together instead of a second watch."
            activityLog.record("Watch merged · \(date) · \(existing.parkPreference.shortName) + \(park.shortName) · Either")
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
        if let item = watchlist.first(where: { $0.date == date && $0.parkPreference == park }),
           let restored = item.restoredResult() {
            return restored
        }
        return publicPreview.first(where: { $0.date == date && $0.parkPreference == park })
    }

    /// Runs an availability check immediately (Check Now, pull-to-refresh, Watch Today).
    /// Waits for any in-flight check, bypasses the poll interval, and restarts the countdown.
    func checkNow(reason: String) async {
        if isClearingSession {
            activityLog.record("Skipped poll · reset in progress")
            return
        }
        if awaitingSignInAfterReset {
            activityLog.record("Skipped poll · sign in required after reset")
            return
        }
        if isBrowserPresented && !DisneyBrowserModalPresenter.Coordinator.isBrowserOnScreen() {
            // The browser flag was left set although no sheet is on screen.
            activityLog.record("Cleared a stale Disney browser flag before \(reason)")
            isBrowserPresented = false
            session.setBrowserVisible(false)
        }
        var waited = 0
        while isRefreshing && waited < 500 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        await refresh(reason: reason, force: true)
        if session.liveWebViews {
            restartForegroundPolling()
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
        if isClearingSession {
            activityLog.record("Skipped poll · reset in progress")
            return
        }
        if awaitingSignInAfterReset {
            activityLog.record("Skipped poll · sign in required after reset")
            return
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
        let generation = checkGeneration
        defer {
            if generation == checkGeneration {
                isRefreshing = false
            }
        }

        pruneWatchlist()
        activityLog.record("Poll start · reason \(reason) · dates \(watchlist.count)")
        do {
            _ = try await AsyncTimeout.run(seconds: CheckTimeouts.wholeCheck, label: "Availability check") {
                await self.performRefresh(reason: reason, generation: generation)
                return true
            }
        } catch {
            guard generation == checkGeneration else {
                activityLog.record("Discarded stale check after session or selection change")
                return
            }
            await markCheckFailed(error, reason: reason)
        }
    }

    private func performRefresh(reason: String, generation: Int) async {
        await session.refreshPartyDetection()
        guard generation == checkGeneration else {
            activityLog.record("Discarded stale check after session or selection change")
            return
        }
        mergeDetectedPasses()
        activityLog.record(
            "Session \(sessionActiveLabel) · loginPage \(session.loginRequired) · passes \(selectedPasses.count) · \(selectedPasses.map(\.passType).filter { !$0.isEmpty }.joined(separator: ", "))",
            verbose: true
        )

        let start = ParkCalendar.todayString()
        let end = ParkCalendar.todayString(now: ParkCalendar.addingMonths(4))
        var publicDays: [DayAvailability] = []
        if session.liveWebViews && (settings.allowPublicCalendarPreview || needsSignIn) {
            publicDays = (try? await PublicCalendarClient.shared.fetch(productType: calendarProductType)) ?? []
            publicPreview = AvailabilityIntersection.publicPreview(days: publicDays, preference: settings.defaultParkPreference)
        } else if !calendarDays.isEmpty {
            publicDays = calendarDays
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
            await applyWatchlistResults(verified: false, staleVerified: true)
            finishPoll(reason: reason)
            return
        }

        if passes.isEmpty {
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
            await applyWatchlistResults(verified: false, staleVerified: true)
            finishPoll(reason: reason)
            return
        }

        if selectedPasses.isEmpty {
            snapshot = nil
            statusMessage = "Select at least one Magic Key pass to verify availability."
            pollDetail = "No passes selected"
            recordOutcome(.noPasses, detail: "No passes selected · availability was not checked")
            activityLog.record("Check skipped · no passes selected")
            await applyWatchlistResults(verified: false, staleVerified: true)
            finishPoll(reason: reason)
            return
        }

        do {
            let party = selectedPasses
            activityLog.record("Check mode Verified Pass Availability · \(party.count) passes")
            let calendars = try await session.fetchSignedInAvailability(
                passes: party,
                startDate: start,
                endDate: end
            )
            guard generation == checkGeneration else {
                activityLog.record("Discarded stale check after session or selection change")
                return
            }
            guard !party.isEmpty else {
                throw AvailabilityCheckError(message: "An empty party cannot be verified.", authenticationFailure: false)
            }
            if session.liveWebViews || session.availabilityFetchOverride != nil {
                guard PartyAvailability.coversSelection(calendars, selectedVisualIds: party.map(\.visualId)) else {
                    throw AvailabilityCheckError(
                        message: "Verified Pass Availability returned no party calendar for the selected passes.",
                        authenticationFailure: false
                    )
                }
            }
            var resultsByDate: [String: DateAvailabilityResult] = [:]
            // Calendar filters read DL, DCA, and Either separately. Store every
            // preference so a single-park view does not fall back to the public calendar.
            let preferences = Set(ParkPreference.allCases)
            for preference in preferences {
                let results = AvailabilityIntersection.intersect(
                    calendars: calendars,
                    selectedVisualIds: party.map(\.visualId),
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

            let successStatus = session.lastAvailabilityDiagnostic?.status ?? 0
            guard (200..<300).contains(successStatus) else {
                throw AvailabilityCheckError(
                    message: "Verified Pass Availability did not get a successful Disney response (HTTP \(successStatus)).",
                    authenticationFailure: false
                )
            }
            availabilityAuthRejected = false
            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .verifiedSignedIn,
                signedIn: true,
                resultsByDate: resultsByDate,
                errorMessage: nil
            )
            statusMessage = "Verified against \(party.count) signed-in pass\(party.count == 1 ? "" : "es")."
            pollDetail = "Verified (\(party.count) passes)"
            recordOutcome(.verified, detail: "Verified against \(party.count) signed-in pass\(party.count == 1 ? "" : "es")")
            logAvailabilityDiagnostic(date: watchlist.first?.date ?? start)
            await applyWatchlistResults(verified: true, staleVerified: false)
            logWatchlistResults(verified: true)
            finishPoll(reason: reason)
        } catch {
            guard generation == checkGeneration else {
                activityLog.record("Discarded stale check after session or selection change")
                return
            }
            await markCheckFailed(error, reason: reason)
        }
    }

    private func markCheckFailed(_ error: Error, reason: String) async {
        let failure = AvailabilityCheckError.describe(error)
        if AvailabilityCheckError.isAuthenticationFailure(error) {
            availabilityAuthRejected = true
        }
        snapshot = AvailabilitySnapshot(
            fetchedAt: Date(),
            source: snapshot?.source ?? .publicCalendarUnverified,
            signedIn: hasActiveDisneySession,
            resultsByDate: staleResultsFromWatchlist(),
            errorMessage: failure
        )
        statusMessage = availabilityAuthRejected
            ? "Disney rejected the signed-in availability request. Sign in again to verify."
            : (hasActiveDisneySession
                ? "Signed-in availability check failed. Last verified result stays marked stale."
                : "Sign In Required for Verified Pass Availability")
        pollDetail = "Public Calendar Fallback · \(failure)"
        activityLog.record("Check mode Public Calendar Fallback · \(failure)")
        if AvailabilityCheckError.isAuthenticationFailure(error) {
            activityLog.record("Verified availability was rejected (authentication required). The party page can still look signed in while loginPage is false; Disney did not accept the availability request.")
        }
        logAvailabilityDiagnostic(date: watchlist.first?.date)
        recordOutcome(.failed, detail: failure)
        await applyWatchlistResults(verified: false, staleVerified: true)
        logWatchlistResults(verified: false)
        finishPoll(reason: reason)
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
        // Stop the watch loop and drop signed-in state before any WebKit await.
        // A cookie count that hangs must not leave the old session on screen.
        checkGeneration += 1
        pollTask?.cancel()
        pollTask = nil
        pollLoopID = UUID()
        awaitingSignInAfterReset = true
        isRefreshing = false
        availabilityAuthRejected = false
        passes = []
        store.savePasses(passes)
        snapshot = nil
        detectPassesMessage = nil
        watchTodayMessage = nil
        lastCheckOutcome = .notChecked
        lastCheckDetail = nil
        lastCheckAt = nil
        nextPollAt = nil
        store.clearLastCheck()
        statusMessage = "Disney session cleared. Sign in to verify pass availability."
        pollDetail = "Session cleared · sign in required"
        sessionResetMessage = "Cookies and session cleared. Sign in to Disney again."
        session.cancelQuickBook()
        if isBrowserPresented {
            dismissBrowserFromUser()
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        let cookiesBefore = await session.cookieNamesForTesting().count
        activityLog.record("Clear Cookies & Reset Session requested · cookies before \(cookiesBefore)")
        await session.clearWebsiteDataAndReset()
        // Detection that raced the wipe must not restore the old party.
        passes = []
        store.savePasses(passes)
        snapshot = nil
        lastCheckOutcome = .notChecked
        lastCheckDetail = nil
        for index in watchlist.indices {
            watchlist[index].lastResultStale = watchlist[index].lastCheckedAt != nil
        }
        store.saveWatchlist(watchlist)
        let cookiesAfter = await session.cookieNamesForTesting().count
        activityLog.record("Reset · cookies after wipe · \(cookiesAfter)")
        if cookiesAfter > 0 || session.isSignedIn || !session.detectedPasses.isEmpty || !passes.isEmpty {
            activityLog.record("Reset error · session still present · cookies \(cookiesAfter) · signedIn \(session.isSignedIn) · passes \(session.detectedPasses.count)")
        } else {
            activityLog.record("Reset · signed out · passes 0")
        }
        activityLog.record("Reset complete")
        // Do not resume polling until a new sign-in succeeds.
        if openSignIn {
            try? await Task.sleep(nanoseconds: 300_000_000)
            presentBrowser()
            activityLog.record("Reset · presenting fresh Disney sign-in")
            let request = browserPresentationRequest
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let self, self.awaitingSignInAfterReset else { return }
                if !self.isBrowserPresented || !DisneyBrowserModalPresenter.Coordinator.isBrowserOnScreen() {
                    self.presentBrowser()
                    self.activityLog.record("Reset · retried fresh Disney sign-in · request \(request)")
                }
            }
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
        persistLastCheck()
        activityLog.record("Poll end · reason \(reason) · \(pollDetail)")
    }

    private func persistLastCheck() {
        store.saveLastCheck(
            LastCheckRecord(
                checkedAt: lastCheckAt,
                outcome: lastCheckOutcome.rawValue,
                detail: lastCheckDetail,
                statusMessage: statusMessage,
                pollDetail: pollDetail,
                snapshot: snapshot
            )
        )
    }

    private func restoreLastCheck() {
        guard let record = store.loadLastCheck() else { return }
        lastCheckAt = record.checkedAt
        lastCheckOutcome = CheckOutcome(rawValue: record.outcome) ?? .notChecked
        lastCheckDetail = record.detail
        if !record.statusMessage.isEmpty {
            statusMessage = record.statusMessage
        }
        if !record.pollDetail.isEmpty {
            pollDetail = record.pollDetail
        }
        snapshot = record.snapshot
        if lastCheckFailedAuthentication {
            availabilityAuthRejected = true
        }
    }

    private func staleResultsFromWatchlist() -> [String: DateAvailabilityResult] {
        var results: [String: DateAvailabilityResult] = [:]
        for item in watchlist {
            guard var restored = item.restoredResult() else { continue }
            restored.isStale = true
            results["\(item.date)|\(item.parkPreference.rawValue)"] = restored
            results[item.date] = restored
        }
        return results
    }

    private func logAvailabilityDiagnostic(date: String?) {
        var diagnostic = session.lastAvailabilityDiagnostic
            ?? SignedInAvailabilityClient.shared.lastDiagnostic
            ?? AvailabilityDiagnostic(endpoint: "availability", status: 0, tokenSource: SignedInAvailabilityClient.shared.lastTokenSource, date: date)
        if let date, !date.isEmpty {
            diagnostic.date = date
        }
        activityLog.record(
            diagnostic.redactedLogLine(appVersion: AppVersion.marketing, build: AppVersion.build),
            verbose: true
        )
    }

    private func logWatchlistResults(verified: Bool) {
        for item in watchlist {
            let result = snapshot?.resultsByDate["\(item.date)|\(item.parkPreference.rawValue)"] ?? snapshot?.resultsByDate[item.date]
            let label: String
            if verified, result?.source == .verifiedSignedIn, result?.verifiedAvailable == true {
                label = "Verified Available"
            } else if verified, result?.source == .verifiedSignedIn {
                label = "Unavailable"
            } else if verified {
                label = "Unverified · no successful per-park response"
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

    private func applyWatchlistResults(verified: Bool, staleVerified: Bool) async {
        let previous = watchlist
        let partyCount = selectedPasses.count
        for index in watchlist.indices {
            let item = watchlist[index]
            let key = "\(item.date)|\(item.parkPreference.rawValue)"
            let result = snapshot?.resultsByDate[key] ?? snapshot?.resultsByDate[item.date]
            if verified {
                watchlist[index].lastCheckedAt = Date()
                watchlist[index].lastSource = .verifiedSignedIn
                watchlist[index].lastVerifiedAvailable = result?.verifiedAvailable == true
                watchlist[index].lastResultStale = false
                watchlist[index].lastAvailableParks = result?.availableParks ?? []
                watchlist[index].lastSelectedPassCount = partyCount
            } else if staleVerified, item.lastSource == .verifiedSignedIn {
                watchlist[index].lastResultStale = true
            } else {
                watchlist[index].lastCheckedAt = Date()
                watchlist[index].lastSource = .publicCalendarUnverified
                watchlist[index].lastVerifiedAvailable = false
                watchlist[index].lastResultStale = false
            }
        }
        store.saveWatchlist(watchlist)

        guard verified, partyCount > 0, settings.notificationsEnabled else { return }
        // Notification delivery must not hold the availability check open. A hung
        // UNUserNotificationCenter call previously made verified checks time out.
        for item in WatchlistMatcher.newlyVerified(previous: previous, updated: watchlist) {
            let date = item.date
            let park = item.parkPreference
            Task {
                do {
                    try await NotificationService.shared.notifyVerifiedAvailability(
                        date: date,
                        park: park,
                        passCount: partyCount
                    )
                } catch {
                    self.activityLog.record("Notification failed · \(error.localizedDescription)")
                }
            }
        }
    }

    private func startForegroundPolling() {
        if awaitingSignInAfterReset || isClearingSession { return }
        if pollTask != nil { return }
        let loopID = UUID()
        pollLoopID = loopID
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard self.pollLoopID == loopID else { return }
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

    func restartForegroundPolling() {
        pollTask?.cancel()
        pollTask = nil
        startForegroundPolling()
    }
}


enum CheckOutcome: String, Equatable {
    case notChecked
    case verified
    case failed
    case signedOut
    case noPasses
}

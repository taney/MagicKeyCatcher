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
    @Published var isRefreshing = false
    @Published var statusMessage = "Sign in to verify pass availability."
    @Published var selectedSection: AppSection = .home
    @Published var selectedDate: String?
    @Published var bookingDate: String?
    @Published var companionStatus: String?
    @Published var isBrowserPresented = false
    @Published var isDetectingPasses = false
    @Published var detectPassesMessage: String?
    private var browserGate = BrowserPresentationGate()

    let session: DisneySessionController
    private let store: PersistenceStore
    private var pollTask: Task<Void, Never>?
    private var started = false
    private var cancellables = Set<AnyCancellable>()

    init(store: PersistenceStore = .shared, liveSession: Bool = true) {
        self.store = store
        self.session = DisneySessionController(liveWebViews: liveSession)
        self.settings = store.loadSettings()
        self.watchlist = store.loadWatchlist()
        self.passes = store.loadPasses()
        session.objectWillChange
            .sink { [weak self] _ in
                guard let self else { return }
                // objectWillChange fires before @Published values update.
                Task { @MainActor in
                    self.mergeDetectedPasses()
                    self.objectWillChange.send()
                }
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

    var needsSignIn: Bool {
        !session.isSignedIn
    }

    var needsPassSync: Bool {
        session.isSignedIn && selectedPasses.isEmpty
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
        let detected = session.detectedPasses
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
        passes = merged
        persistPasses()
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
        addWatch(date: ParkCalendar.todayString(), park: settings.defaultParkPreference)
        Task { await refresh(reason: "watch-today") }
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

    func refresh(reason: String) async {
        if isBrowserPresented && reason != "browser-dismissed" {
            noteBrowserCaptureOrRefresh()
            await session.captureVisibleBrowserState()
            mergeDetectedPasses()
            return
        }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        await session.refreshPartyDetection()
        mergeDetectedPasses()

        let start = ParkCalendar.todayString()
        let end = ParkCalendar.dayFormatter.string(from: ParkCalendar.addingMonths(4))
        var publicDays: [DayAvailability] = []
        if settings.allowPublicCalendarPreview || needsSignIn {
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
            await applyWatchlistResults(verified: false)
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
            await applyWatchlistResults(verified: false)
            return
        }

        do {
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
            await applyWatchlistResults(verified: true)
        } catch {
            snapshot = AvailabilitySnapshot(
                fetchedAt: Date(),
                source: .publicCalendarUnverified,
                signedIn: session.isSignedIn,
                resultsByDate: [:],
                errorMessage: error.localizedDescription
            )
            statusMessage = session.isSignedIn
                ? "Signed-in availability check failed. Public calendar remains unverified."
                : "Sign In Required for Verified Pass Availability"
            await applyWatchlistResults(verified: false)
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
                try? await Task.sleep(nanoseconds: UInt64((base + jitter) * 1_000_000_000))
                if Task.isCancelled { return }
                await self.refresh(reason: "poll")
            }
        }
    }
}

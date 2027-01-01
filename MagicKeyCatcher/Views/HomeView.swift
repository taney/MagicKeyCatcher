import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                SignInBanner()
                CheckResultBanner()
                watchTodayButton
                if let message = model.watchTodayMessage {
                    Label(message, systemImage: "calendar.badge.checkmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("watchTodayMessage")
                }
                checkNowButton
                statusCard
                watchlistSection
                PollStatusBar()
                VersionFooter()
            }
            .padding()
            .safeAreaPadding(.horizontal)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .refreshable {
            await model.checkNow(reason: "pull-to-refresh")
        }
        .navigationTitle("MagicKeyCatcher")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.checkNow(reason: "manual") }
                } label: {
                    if model.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .accessibilityLabel("Refresh availability")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pass-first reservation watch")
                .font(.title2.weight(.bold))
            Text("Alerts fire only when every selected Magic Key pass is verified available.")
                .foregroundStyle(.secondary)
            Text(AppVersion.label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var watchTodayButton: some View {
        Button(action: model.watchToday) {
            Label("Watch Today", systemImage: "sun.max.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .tint(model.parkTheme.accent)
        .accessibilityHint("Adds today to the watchlist and checks signed-in availability")
    }

    private var checkNowButton: some View {
        Button {
            Task { await model.checkNow(reason: "check-now") }
        } label: {
            Label(model.isRefreshing ? "Checking…" : "Check Now", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .disabled(model.isRefreshing)
        .accessibilityHint("Runs an availability check immediately and restarts the countdown")
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.statusMessage)
                .font(.subheadline)
            if let detail = model.lastCheckDetail, model.lastCheckOutcome == .failed {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if model.isRefreshing {
                Label("Checking availability…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let last = model.lastCheckAt {
                Text("Last check \(last.formatted(date: .omitted, time: .shortened)) · \(outcomeLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Label("\(model.selectedPasses.count) passes selected", systemImage: "checkmark.seal")
                Spacer()
                Text(model.settings.refreshInterval.title)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var outcomeLabel: String {
        switch model.lastCheckOutcome {
        case .verified: return "Verified"
        case .failed: return "Signed-in check failed"
        case .signedOut: return "Sign-in required"
        case .noPasses: return "No passes synced"
        case .notChecked: return "Not checked yet"
        }
    }

    private var watchlistSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Watchlist")
                .font(.headline)
            if model.watchlist.isEmpty {
                ContentUnavailableView(
                    "No watched dates",
                    systemImage: "calendar.badge.plus",
                    description: Text("Use Watch Today or add dates from Calendar.")
                )
            } else {
                ForEach(model.watchlist) { item in
                    WatchlistRow(item: item)
                }
            }
        }
    }
}

struct PollStatusBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Circle()
                        .fill(model.hasActiveDisneySession ? model.parkTheme.available : model.parkTheme.soldOut)
                        .frame(width: 8, height: 8)
                }
                Text(model.monitorLine(now: context.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(model.monitorLine(now: context.date))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await model.checkNow(reason: "status-bar") }
        }
        .accessibilityHint("Tap to check now")
        .accessibilityAddTraits(.isButton)
    }
}

struct WatchlistRow: View {
    @EnvironmentObject private var model: AppModel
    let item: WatchlistItem

    var body: some View {
        let result = model.snapshot?.resultsByDate["\(item.date)|\(item.parkPreference.rawValue)"]
            ?? model.result(for: item.date, park: item.parkPreference)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ParkCalendar.displayString(for: item.date))
                        .font(.headline)
                    Text(WatchlistMerge.label(preference: item.parkPreference, availableParks: result?.availableParks ?? item.lastAvailableParks))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let checked = item.lastCheckedAt {
                        Text("Last checked \(checked.formatted(date: .omitted, time: .shortened))\(item.lastResultStale ? " · stale" : "")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                }
                AvailabilityBadge(result: result)
            }
            if result?.isFalsePositive == true {
                Text("Public calendar looked open, but signed-in pass availability is sold out.")
                    .font(.caption)
                    .foregroundStyle(model.parkTheme.soldOut)
            }
            HStack {
                if model.canOfferBook(date: item.date, park: item.parkPreference, result: result) {
                    Button("Book") {
                        model.presentBrowser(bookingDate: item.date)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Spacer()
                Button("Remove", role: .destructive) {
                    model.removeWatch(item)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Shows the exact reason the last signed-in availability check failed, with a
/// direct path to clear the Disney session and sign in again.
struct CheckResultBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.lastCheckOutcome == .failed {
            VStack(alignment: .leading, spacing: 8) {
                Label("Signed-in availability check failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                Text(model.lastCheckDetail ?? "Disney did not return verified availability.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if let last = model.lastCheckAt {
                    Text("Last attempt \(last.formatted(date: .omitted, time: .standard)) · Public calendar results stay unverified.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Check Now") {
                        Task { await model.checkNow(reason: "error-banner") }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isRefreshing)
                    if model.lastCheckFailedAuthentication {
                        Button("Clear Session & Sign In") {
                            Task { await model.clearSessionAndCookies() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isClearingSession)
                    } else {
                        Button("Open Disney Session") {
                            model.openDisneySession()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

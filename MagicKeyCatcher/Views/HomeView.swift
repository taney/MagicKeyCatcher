import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                SignInBanner()
                watchTodayButton
                statusCard
                watchlistSection
                PollStatusBar()
                VersionFooter()
            }
            .padding()
            .safeAreaPadding(.horizontal)
        }
        .background(Color(.systemBackground))
        .navigationTitle("MagicKeyCatcher")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.refresh(reason: "manual") }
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

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.needsSignIn ? model.statusMessage : (model.hasActiveDisneySession && model.statusMessage.localizedCaseInsensitiveContains("sign in") ? "Session active. Verified checks use the signed-in Disney session." : model.statusMessage))
                .font(.subheadline)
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
                    Text(item.parkPreference.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                AvailabilityBadge(result: result)
            }
            if result?.isFalsePositive == true {
                Text("Public calendar looked open, but signed-in pass availability is sold out.")
                    .font(.caption)
                    .foregroundStyle(model.parkTheme.soldOut)
            }
            HStack {
                if result?.verifiedAvailable == true {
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

import SwiftUI

struct SignInBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.needsSignIn {
            signInBanner
        } else if model.needsPassSync {
            passSyncBanner
        } else if model.needsPassSelection {
            selectionBanner
        }
    }

    private var signInBanner: some View {
        banner(
            title: "Sign In Required for Verified Pass Availability",
            detail: "Disney’s public blockout calendar can show a date as open even when your Magic Key party is sold out. Sign in once so MagicKeyCatcher can check every selected pass."
        )
    }

    private var passSyncBanner: some View {
        banner(
            title: "Signed in · passes not synced yet",
            detail: "The Disney session is active, but MagicKeyCatcher has not stored the Magic Key party yet. Open the reservation page or tap Detect Passes."
        )
    }

    private var selectionBanner: some View {
        banner(
            title: "No passes selected",
            detail: "Verified availability checks the selected Magic Key party together. Select at least one pass on the Passes tab."
        )
    }

    private func banner(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Open Disney Account / Passes") {
                model.selectedSection = .passes
                model.presentBrowser()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct AvailabilityBadge: View {
    let result: DateAvailabilityResult?

    var body: some View {
        let title = result?.badgeTitle ?? "Not checked"
        let verified = result?.source == .verifiedSignedIn && result?.verifiedAvailable == true && result?.isStale != true
        let unverifiedOpen = result?.source == .publicCalendarUnverified && result?.publicCalendarAvailable == true
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background(verified: verified, unverifiedOpen: unverifiedOpen), in: Capsule())
            .foregroundStyle(verified ? Color.white : Color.primary)
    }

    private func background(verified: Bool, unverifiedOpen: Bool) -> Color {
        if verified { return ParkTheme.castleNight.available }
        if unverifiedOpen { return Color.accentColor.opacity(0.28) }
        if result?.isFalsePositive == true { return ParkTheme.castleNight.soldOut.opacity(0.35) }
        return Color.secondary.opacity(0.15)
    }
}

struct VersionFooter: View {
    var body: some View {
        Text("MagicKeyCatcher \(AppVersion.label)")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
    }
}

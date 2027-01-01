import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Light or Dark", selection: Binding(
                    get: { model.settings.appearance },
                    set: { value in model.updateSettings { $0.appearance = value } }
                )) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                ForEach(ParkTheme.allCases) { theme in
                    Button {
                        model.selectTheme(theme)
                    } label: {
                        HStack {
                            HStack(spacing: 4) {
                                Circle().fill(theme.accent).frame(width: 16, height: 16)
                                Circle().fill(theme.accentSoft).frame(width: 16, height: 16)
                                Circle().fill(theme.available).frame(width: 16, height: 16)
                                Circle().fill(theme.soldOut).frame(width: 16, height: 16)
                            }
                            Text(theme.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            if model.parkTheme == theme {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                }
            }

            Section("Polling") {
                Picker("Refresh interval", selection: Binding(
                    get: { model.settings.refreshInterval },
                    set: { value in model.updateSettings { $0.refreshInterval = value } }
                )) {
                    ForEach(RefreshInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                Stepper(
                    "Jitter: \(model.settings.jitterSeconds)s",
                    value: Binding(
                        get: { model.settings.jitterSeconds },
                        set: { value in model.updateSettings { $0.jitterSeconds = value } }
                    ),
                    in: 0...30
                )
                Toggle("Local notifications", isOn: Binding(
                    get: { model.settings.notificationsEnabled },
                    set: { value in model.updateSettings { $0.notificationsEnabled = value } }
                ))
                Toggle("Allow Public Calendar (Unverified) preview", isOn: Binding(
                    get: { model.settings.allowPublicCalendarPreview },
                    set: { value in model.updateSettings { $0.allowPublicCalendarPreview = value } }
                ))
            }

            Section("Disney session") {
                Button {
                    model.openDisneySession()
                } label: {
                    Label(model.hasActiveDisneySession ? "Open Disney Session / Re-sign In" : "Sign In to Disney", systemImage: "safari")
                }
                ClearSessionButton()
                if let message = model.sessionResetMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Clearing cookies signs you out of Disney inside MagicKeyCatcher, removes synced passes, and opens a fresh Disney sign-in. Your watchlist and pass selection are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Default park") {
                Picker("Park preference", selection: Binding(
                    get: { model.settings.defaultParkPreference },
                    set: { value in model.updateSettings { $0.defaultParkPreference = value } }
                )) {
                    ForEach(ParkPreference.allCases) { park in
                        Text(park.displayName).tag(park)
                    }
                }
            }

            Section("Public calendar product type") {
                TextField("inspire-key-pass", text: Binding(
                    get: { model.settings.publicCalendarProductType },
                    set: { value in model.updateSettings { $0.publicCalendarProductType = value } }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Text("Used only for the unverified public preview. Verified checks always use your signed-in passes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Optional companion watcher") {
                TextField("https://watcher.example.local", text: Binding(
                    get: { model.settings.companionWatcherURL },
                    set: { value in model.updateSettings { $0.companionWatcherURL = value } }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                Button("Test companion URL") {
                    Task { await model.pingCompanion() }
                }
                if let status = model.companionStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Leave this empty unless you run your own watcher. MagicKeyCatcher does not ship with a default server address.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Diagnostics") {
                Button("Copy debug log") {
                    UIPasteboard.general.string = model.debugLogText()
                }
                Toggle("Verbose logging", isOn: Binding(
                    get: { model.activityLog.verboseEnabled },
                    set: { model.activityLog.verboseEnabled = $0 }
                ))
                NavigationLink("Verbose Log") {
                    ActivityLogView()
                }
            }

            Section("About") {
                LabeledContent("Version", value: AppVersion.marketing)
                LabeledContent("Build", value: AppVersion.build)
                Text("MagicKeyCatcher is an unofficial Magic Key helper and is not affiliated with The Walt Disney Company.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
    }
}

struct ActivityLogView: View {
    @EnvironmentObject private var model: AppModel
    @State private var revision = 0

    var body: some View {
        let _ = revision
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(model.activityLog.entries.reversed()) { entry in
                    Text(entry.line)
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle("Verbose Log")
        .onReceive(model.activityLog.objectWillChange) { _ in
            revision += 1
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Copy Log") {
                    UIPasteboard.general.string = model.activityLog.exportedText
                }
                Button("Clear Log", role: .destructive) {
                    model.activityLog.clear()
                }
            }
        }
    }
}

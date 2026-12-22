import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(
                    get: { model.settings.appearance },
                    set: { value in model.updateSettings { $0.appearance = value } }
                )) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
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

import SwiftUI

struct PassesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: DisneySessionController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Disney Account / Passes")
                    .font(.title2.weight(.bold))
                Text("Sign in once in the Disneyland reservation page. MagicKeyCatcher keeps the session cookies and reads the Magic Key passes linked to your account.")
                    .foregroundStyle(.secondary)

                SignInBanner()

                HStack {
                    Button {
                        model.openDisneySession()
                    } label: {
                        Label(model.sessionActiveLabel, systemImage: model.hasActiveDisneySession ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Opens the Disney session page so you can inspect it or sign in again")
                    Button("Detect Passes") {
                        Task { await model.detectPasses() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isDetectingPasses)
                }

                if model.hasActiveDisneySession {
                    Button {
                        model.openDisneySession()
                    } label: {
                        Label("Open Disney Session / Re-sign In", systemImage: "safari")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                }

                ClearSessionButton()

                if let message = model.sessionResetMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if model.isDetectingPasses {
                    ProgressView("Detecting passes…")
                }
                if let message = model.detectPassesMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if model.passes.isEmpty {
                    Text(session.captureDiagnostics)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }

                Toggle("Select All", isOn: Binding(
                    get: { !model.passes.isEmpty && model.passes.allSatisfy(\.isSelected) },
                    set: { model.selectAllPasses($0) }
                ))

                if model.passes.isEmpty {
                    ContentUnavailableView(
                        "No passes detected yet",
                        systemImage: "person.text.rectangle",
                        description: Text("Open the Disney reservation page, sign in, then tap Detect Passes.")
                    )
                } else {
                    ForEach(model.passes) { pass in
                        Toggle(isOn: Binding(
                            get: { pass.isSelected },
                            set: { model.setPassSelected(pass.visualId, isSelected: $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pass.displayName)
                                Text(pass.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding()
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                VersionFooter()
            }
            .padding()
        }
        .navigationTitle("Passes")
    }
}

struct DisneyBrowserSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: DisneySessionController
    let bookingDate: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DisneyBrowserWebView(webView: session.browserWebView)
                    .id(session.webViewEpoch)
                HStack(spacing: 10) {
                    Text(session.syncStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Scan Page Now") {
                        Task {
                            await session.scanPageNow()
                            model.mergeDetectedPasses()
                        }
                    }
                    .font(.caption.weight(.semibold))
                    if !session.detectedPasses.isEmpty {
                        Button("Use these passes") {
                            model.useDetectedPasses()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
                .navigationTitle(bookingDate == nil ? "Disney Sign In" : "Quick Book")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            Task { await model.finishBrowserSession() }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Reload") { session.reloadBrowser() }
                    }
                    if let bookingDate {
                        ToolbarItem(placement: .bottomBar) {
                            Button("Select passes & jump to \(bookingDate)") {
                                Task {
                                    await session.runQuickBook(
                                        visualIds: model.selectedPasses.map(\.visualId),
                                        date: bookingDate
                                    )
                                }
                            }
                        }
                    }
                }
                .task(id: bookingDate ?? "session") {
                    let generation = model.currentQuickBookGeneration
                    session.setBrowserVisible(true)
                    session.ensureBrowserReady()
                    await session.waitUntilBrowserSettled()
                    guard !Task.isCancelled, model.quickBookStillPresented(generation: generation) || bookingDate == nil else { return }
                    await session.captureVisibleBrowserState()
                    if let bookingDate {
                        guard !Task.isCancelled, model.quickBookStillPresented(generation: generation) else { return }
                        await session.runQuickBook(
                            visualIds: model.selectedPasses.map(\.visualId),
                            date: bookingDate
                        )
                    }
                }
        }
    }
}

/// Clears Disney cookies, WebKit storage, and synced passes after confirmation.
struct ClearSessionButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false

    var body: some View {
        Button(role: .destructive) {
            confirming = true
        } label: {
            if model.isClearingSession {
                ProgressView()
            } else {
                Label("Clear Cookies & Reset Session", systemImage: "trash")
            }
        }
        .buttonStyle(.bordered)
        .disabled(model.isClearingSession)
        .confirmationDialog(
            "Clear Disney cookies and reset the session?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Clear Cookies & Reset Session", role: .destructive) {
                Task { await model.clearSessionAndCookies() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This signs you out of Disney inside MagicKeyCatcher, removes synced passes, and opens a fresh Disney sign-in. Your watchlist and pass selection are kept for when the same passes return.")
        }
    }
}

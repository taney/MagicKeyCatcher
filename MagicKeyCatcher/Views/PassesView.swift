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
                    Button(session.isSignedIn ? "Session active" : "Sign In") {
                        session.isPresentingBrowser = true
                        session.loadSelectParty()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Detect Passes") {
                        Task {
                            await session.refreshPartyDetection()
                            model.mergeDetectedPasses()
                        }
                    }
                    .buttonStyle(.bordered)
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
        .onChange(of: model.bookingDate) { _, newValue in
            if newValue != nil {
                session.isPresentingBrowser = true
            }
        }
    }
}

struct DisneyBrowserSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: DisneySessionController
    @Environment(\.dismiss) private var dismiss
    let bookingDate: String?

    var body: some View {
        NavigationStack {
            DisneyBrowserWebView(webView: session.browserWebView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(bookingDate == nil ? "Disney Sign In" : "Quick Book")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            model.bookingDate = nil
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Reload") { session.loadSelectParty() }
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
                .task {
                    session.loadSelectParty()
                    if let bookingDate {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        await session.runQuickBook(
                            visualIds: model.selectedPasses.map(\.visualId),
                            date: bookingDate
                        )
                    }
                }
        }
    }
}

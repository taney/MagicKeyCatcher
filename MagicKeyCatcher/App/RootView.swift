import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: DisneySessionController

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                FullBleedBackground()
                if proxy.size.width >= DuoLayout.twoPaneMinimumWidth {
                    splitLayout
                } else {
                    compactTabs
                }
                HiddenSessionWebView(webView: session.sessionWebView)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea(.container, edges: [])
        .sheet(isPresented: $session.isPresentingBrowser, onDismiss: {
            model.bookingDate = nil
            Task {
                await session.refreshPartyDetection()
                model.mergeDetectedPasses()
                await model.refresh(reason: "browser-dismissed")
            }
        }) {
            DisneyBrowserSheet(bookingDate: model.bookingDate)
                .environmentObject(model)
                .environmentObject(session)
        }
    }

    private var compactTabs: some View {
        TabView(selection: $model.selectedSection) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { sectionView(section) }
                    .tabItem { Label(section.title, systemImage: section.systemImage) }
                    .tag(section)
            }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView {
            List(AppSection.allCases) { section in
                Button {
                    model.selectedSection = section
                } label: {
                    Label(section.title, systemImage: section.systemImage)
                }
                .foregroundStyle(model.selectedSection == section ? Color.accentColor : Color.primary)
            }
            .navigationTitle("MagicKeyCatcher")
            .safeAreaInset(edge: .bottom) {
                VersionFooter()
            }
        } detail: {
            NavigationStack {
                sectionView(model.selectedSection)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sectionView(_ section: AppSection) -> some View {
        switch section {
        case .home:
            HomeView()
        case .calendar:
            CalendarWatchlistView()
        case .passes:
            PassesView()
        case .settings:
            SettingsView()
        }
    }
}

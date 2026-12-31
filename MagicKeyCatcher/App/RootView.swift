import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: DisneySessionController

    var body: some View {
        GeometryReader { proxy in
            let useSplit = DuoLayout.usesSplitLayout(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
            ZStack {
                FullBleedBackground()
                compactTabs
                    .opacity(useSplit ? 0 : 1)
                    .allowsHitTesting(!useSplit)
                    .accessibilityHidden(useSplit)
                splitLayout
                    .opacity(useSplit ? 1 : 0)
                    .allowsHitTesting(useSplit)
                    .accessibilityHidden(!useSplit)
                HiddenSessionWebView(webView: session.sessionWebView)
                    .id(session.webViewEpoch)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: [])
        .background {
            DisneyBrowserModalPresenter(
                isPresented: model.isBrowserPresented,
                bookingDate: model.bookingDate,
                model: model,
                session: session,
                onUserDismiss: {
                    model.dismissBrowserFromUser()
                    model.handleBrowserDismissedByUser()
                },
                presentationRequest: model.browserPresentationRequest
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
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

import SwiftUI

enum DuoLayout {
    static let twoPaneMinimumWidth: CGFloat = 600
}

struct AdaptiveTwoPane<Primary: View, Secondary: View>: View {
    let primary: Primary
    let secondary: Secondary

    init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width >= DuoLayout.twoPaneMinimumWidth {
                HStack(spacing: 0) {
                    primary
                        .frame(width: min(max(proxy.size.width * 0.38, 280), 380))
                    Divider()
                    secondary
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                primary
            }
        }
    }
}

struct FullBleedBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.05, green: 0.09, blue: 0.20),
                Color(red: 0.10, green: 0.07, blue: 0.18)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

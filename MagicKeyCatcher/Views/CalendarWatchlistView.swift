import SwiftUI

struct CalendarWatchlistView: View {
    @EnvironmentObject private var model: AppModel
    @State private var monthOffset = 0
    @State private var park: ParkPreference = .either

    var body: some View {
        AdaptiveTwoPane {
            calendarPane
        } secondary: {
            detailPane
        }
        .navigationTitle("Calendar & Watchlist")
        .onAppear { park = model.settings.defaultParkPreference }
    }

    private var calendarPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SignInBanner()
                Picker("Park", selection: $park) {
                    ForEach(ParkPreference.allCases) { preference in
                        Text(preference.shortName).tag(preference)
                    }
                }
                .pickerStyle(.segmented)

                monthHeader
                weekdayHeader
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(Array(daysInMonth.enumerated()), id: \.offset) { _, day in
                        dayCell(day)
                    }
                }

                if model.needsSignIn && model.settings.allowPublicCalendarPreview {
                    Text("Public Calendar (Unverified)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.yellow.opacity(0.3), in: Capsule())
                    Text("These colors come from Disney’s public blockout calendar and are not pass-verified.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let selected = model.selectedDate {
                    compactDetail(for: selected)
                }
                VersionFooter()
            }
            .padding()
        }
    }

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let selected = model.selectedDate {
                    Text(ParkCalendar.displayString(for: selected))
                        .font(.title3.weight(.semibold))
                    let result = currentResult(for: selected)
                    AvailabilityBadge(result: result)
                    if result?.isFalsePositive == true {
                        Text("False positive filtered: the public calendar is open, but at least one selected pass is sold out.")
                            .foregroundStyle(.orange)
                    }
                    Button("Watch this date") {
                        model.addWatch(date: selected, park: park)
                    }
                    .buttonStyle(.borderedProminent)
                    if result?.verifiedAvailable == true {
                        Button("Book") {
                            model.bookingDate = selected
                            model.session.isPresentingBrowser = true
                        }
                    }
                } else {
                    ContentUnavailableView("Select a date", systemImage: "calendar", description: Text("Choose a day to watch or book."))
                }
                Divider()
                Text("Watchlist")
                    .font(.headline)
                ForEach(model.watchlist) { item in
                    WatchlistRow(item: item)
                }
            }
            .padding()
        }
    }

    private var monthHeader: some View {
        HStack {
            Button {
                monthOffset -= 1
            } label: {
                Image(systemName: "chevron.left")
            }
            Spacer()
            Text(monthTitle)
                .font(.headline)
            Spacer()
            Button {
                monthOffset += 1
            } label: {
                Image(systemName: "chevron.right")
            }
        }
    }

    private var weekdayHeader: some View {
        HStack {
            ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, day in
                Text(day)
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var monthTitle: String {
        let date = ParkCalendar.calendar.date(byAdding: .month, value: monthOffset, to: Date()) ?? Date()
        let formatter = DateFormatter()
        formatter.calendar = ParkCalendar.calendar
        formatter.timeZone = ParkCalendar.timeZone
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: date)
    }

    private var daysInMonth: [String] {
        let calendar = ParkCalendar.calendar
        let base = calendar.date(byAdding: .month, value: monthOffset, to: Date()) ?? Date()
        let comps = calendar.dateComponents([.year, .month], from: base)
        guard let start = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: start) else { return [] }
        let weekday = calendar.component(.weekday, from: start)
        let leading = Array(repeating: "", count: weekday - 1)
        let days = range.map { day -> String in
            var parts = comps
            parts.day = day
            let date = calendar.date(from: parts) ?? start
            return ParkCalendar.dayFormatter.string(from: date)
        }
        return leading + days
    }

    @ViewBuilder
    private func dayCell(_ day: String) -> some View {
        if day.isEmpty {
            Color.clear.frame(height: 44)
        } else {
            let result = currentResult(for: day)
            let watched = model.watchlist.contains { $0.date == day }
            Button {
                model.selectedDate = day
            } label: {
                VStack(spacing: 2) {
                    Text(String(day.suffix(2)).replacingOccurrences(of: "^0", with: "", options: .regularExpression))
                        .font(.subheadline.weight(.semibold))
                    Circle()
                        .fill(color(for: result))
                        .frame(width: 6, height: 6)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(watched ? Color.accentColor.opacity(0.15) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func compactDetail(for selected: String) -> some View {
        let result = currentResult(for: selected)
        VStack(alignment: .leading, spacing: 8) {
            Text(ParkCalendar.displayString(for: selected))
                .font(.headline)
            AvailabilityBadge(result: result)
            if result?.isFalsePositive == true {
                Text("False positive filtered: the public calendar is open, but at least one selected pass is sold out.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Watch this date") {
                    model.addWatch(date: selected, park: park)
                }
                .buttonStyle(.borderedProminent)
                if result?.verifiedAvailable == true {
                    Button("Book") {
                        model.bookingDate = selected
                        model.session.isPresentingBrowser = true
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func currentResult(for day: String) -> DateAvailabilityResult? {
        if model.needsSignIn {
            return model.publicPreview.first(where: { $0.date == day })
        }
        return model.snapshot?.resultsByDate["\(day)|\(park.rawValue)"] ?? model.snapshot?.resultsByDate[day]
    }

    private func color(for result: DateAvailabilityResult?) -> Color {
        guard let result else { return .clear }
        if result.source == .verifiedSignedIn {
            return result.verifiedAvailable ? .green : .secondary.opacity(0.4)
        }
        return result.publicCalendarAvailable == true ? .yellow : .secondary.opacity(0.3)
    }
}

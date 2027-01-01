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
        .onAppear {
            park = model.settings.defaultParkPreference
            Task { await model.loadCalendar() }
        }
        .onChange(of: monthOffset) { _, _ in
            Task { await model.loadCalendar() }
        }
        .onChange(of: model.calendarProductType) { _, _ in
            Task { await model.loadCalendar(force: true) }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.loadCalendar(force: true) }
                } label: {
                    if model.isLoadingCalendar {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .accessibilityLabel("Refresh calendar")
            }
        }
    }

    private var calendarPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SignInBanner()
                HStack(spacing: 8) {
                    ForEach(CalendarParkFilter.choices) { preference in
                        Button(preference.shortName) {
                            park = preference
                            model.noteCalendarFilter(preference)
                        }
                        .buttonStyle(.bordered)
                        .tint(park == preference ? model.parkTheme.accent : Color.secondary)
                        .accessibilityAddTraits(park == preference ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Park filter")

                monthHeader
                weekdayHeader
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(Array(daysInMonth.enumerated()), id: \.offset) { _, day in
                        dayCell(day)
                    }
                }

                calendarLegend
                if model.isLoadingCalendar && model.calendarDays.isEmpty {
                    ProgressView("Loading this month…")
                        .font(.caption)
                }
                if let error = model.calendarError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Calendar could not be loaded. \(error)")
                            .font(.caption)
                        Button("Retry") {
                            Task { await model.loadCalendar(force: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(10)
                    .background(model.parkTheme.soldOut.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Text("Public calendar colors are unverified until a signed-in pass check confirms the date.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                    Text(detailTitle(for: selected))
                        .font(.subheadline.weight(.semibold))
                    AvailabilityBadge(result: result)
                    if result?.isFalsePositive == true {
                        Text("False positive filtered: the public calendar is open, but at least one selected pass is sold out.")
                            .foregroundStyle(model.parkTheme.soldOut)
                    }
                    Button("Watch this date") {
                        model.addWatch(date: selected, park: park)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(dayKind(for: selected) == .blockedOut)
                    if model.canOfferBook(date: selected, park: park, result: result) {
                        Button("Book") {
                            model.presentBrowser(bookingDate: selected)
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
            let kind = dayKind(for: day)
            let watched = model.watchlist.contains { $0.date == day }
            let selected = model.selectedDate == day
            Button {
                model.selectedDate = day
            } label: {
                VStack(spacing: 2) {
                    Text(String(day.suffix(2)).replacingOccurrences(of: "^0", with: "", options: .regularExpression))
                        .font(.subheadline.weight(.semibold))
                        .strikethrough(kind == .blockedOut)
                    Text(tileCaption(kind, filter: park))
                        .font(.system(size: 8, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(kind == .past ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(tileColor(kind).opacity(kind == .notChecked || kind == .loading ? 0.18 : 0.34), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected || watched ? model.parkTheme.accent : Color.clear, lineWidth: selected ? 2 : 1)
                }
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
            Text(detailTitle(for: selected))
                .font(.subheadline.weight(.semibold))
            AvailabilityBadge(result: result)
            if result?.isFalsePositive == true {
                Text("False positive filtered: the public calendar is open, but at least one selected pass is sold out.")
                    .font(.caption)
                    .foregroundStyle(model.parkTheme.soldOut)
            }
            HStack {
                Button("Watch this date") {
                    model.addWatch(date: selected, park: park)
                }
                .buttonStyle(.borderedProminent)
                .disabled(dayKind(for: selected) == .blockedOut)
                if model.canOfferBook(date: selected, park: park, result: result) {
                    Button("Book") {
                        model.presentBrowser(bookingDate: selected)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func currentResult(for day: String) -> DateAvailabilityResult? {
        verifiedResult(for: day) ?? model.result(for: day, park: park)
    }

    private func verifiedResult(for day: String) -> DateAvailabilityResult? {
        CalendarAvailability.verifiedResult(day: day, park: park, results: model.snapshot?.resultsByDate ?? [:])
    }

    private func dayKind(for day: String) -> CalendarDayKind {
        CalendarAvailability.kind(
            date: day,
            day: model.calendarDay(for: day),
            preference: park,
            verified: verifiedResult(for: day),
            loading: model.isLoadingCalendar
        )
    }

    private func caption(for parks: ParkAvailabilityLabel, filter: ParkPreference) -> String {
        switch filter {
        case .disneylandPark: return "DL"
        case .californiaAdventure: return "DCA"
        case .either: return parks.rawValue
        }
    }

    private func tileCaption(_ kind: CalendarDayKind, filter: ParkPreference) -> String {
        switch kind {
        case .available(let parks): return caption(for: parks, filter: filter)
        case .soldOut: return "Sold out"
        case .blockedOut: return "Blocked"
        case .past: return "Past"
        case .loading: return "…"
        case .notChecked: return " "
        }
    }

    private func tileColor(_ kind: CalendarDayKind) -> Color {
        switch kind {
        case .available: return model.parkTheme.available
        case .soldOut: return model.parkTheme.soldOut
        case .blockedOut: return model.parkTheme.blockedOut
        case .past, .notChecked, .loading: return Color.secondary
        }
    }

    private func detailTitle(for day: String) -> String {
        switch dayKind(for: day) {
        case .available(let parks): return "Available · \(caption(for: parks, filter: park))"
        case .soldOut: return "Sold Out"
        case .blockedOut: return "Blocked out"
        case .past: return "Past date"
        case .loading: return "Checking…"
        case .notChecked: return model.calendarError == nil ? "Not checked" : "Calendar unavailable"
        }
    }

    private var calendarLegend: some View {
        HStack(spacing: 10) {
            legendDot(model.parkTheme.available, "Available")
            legendDot(model.parkTheme.soldOut, "Sold Out")
            legendDot(model.parkTheme.blockedOut, "Blocked Out")
        }
        .font(.caption2)
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }
}

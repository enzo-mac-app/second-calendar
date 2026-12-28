import SwiftUI
import EventKit
import CalendarCore

/// The chosen day in large type, with what there is to say about it.
struct DayFigure: View {
    let day: YMD
    let today: YMD
    @ObservedObject private var settings = AppSettings.shared

    private var lang: AppLanguage { settings.language }

    var body: some View {
        VStack(spacing: 4) {
            Text(Fmt.longDate(day, lang))
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(YMD(2000, 1, 1).days(until: day))))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            line
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkSoft)
                .contentTransition(.opacity)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, PopoverLayout.margin)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    /// 星期一 · 农历冬月二十 · 冬至 · 3 天后.
    private var line: Text {
        var parts = [Text(Fmt.weekday(day, lang))]
        var names: [String] = []
        if settings.lunarVisible {
            let lunar = LunarCache.shared.day(day)
            parts.append(Text("农历\(lunar.monthName)\(lunar.dayName)"))
            names = lunar.allNames
            if !names.isEmpty { parts.append(Text(names.joined(separator: " ")).foregroundStyle(Theme.holiday)) }
        }
        let last = day == today ? countdown(besides: names) : Fmt.distance(day, from: today, lang)
        if !last.isEmpty { parts.append(Text(last)) }
        return parts.dropFirst().reduce(parts[0]) { $0 + Text(" · ") + $1 }
    }

    /// To the next holiday, or today's, unless it is among the `names` already given.
    private func countdown(besides names: [String]) -> String {
        let store = HolidayStore.shared, region = settings.primaryRegion
        if let off = store.marks(on: today, region: region).first(where: { $0.kind == .off })?.name(lang) {
            return names.contains(off) ? "" : String(format: settings.t("countdown_today"), off)
        }
        guard let next = store.nextHoliday(after: today, region: region) else { return "" }
        return Fmt.countdown(next.mark.name(lang), days: today.days(until: next.day), lang)
    }
}

/// Holidays, events and charges on the chosen day, then what time it is for colleagues.
struct DayList: View {
    let day: YMD
    let today: YMD
    let now: Date
    /// Sample events instead of the real calendar (screenshots and recordings).
    let usesSamples: Bool
    @ObservedObject var subscriptions: SubscriptionsModel
    @Binding var isAdding: Bool
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var events = EventsModel.shared
    private let store = HolidayStore.shared

    private var lang: AppLanguage { settings.language }
    private func t(_ key: String) -> String { settings.t(key) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            holidays
            VStack(alignment: .leading, spacing: 3) {
                ListHeading(text: t("events"))
                eventRows
                ForEach(bills) { bill in BillRow(bill: bill, isPaid: bill.day < today, subtitle: t("tab_subscriptions")) { subscriptions.startEditing(bill.subscription) } }
            }
            if !settings.colleagues.isEmpty { colleagues }
        }
    }

    private var bills: [Bill] {
        settings.billsOnCalendar ? Ledger.bills(subscriptions.all, from: day, through: day) : []
    }

    // MARK: Holidays

    @ViewBuilder
    private var holidays: some View {
        let lines = DayInfoBuilder.holidayLines(day, settings: settings, store: store)
        let unknown = settings.primaryRegion != .us && !store.hasData(settings.primaryRegion, year: day.year)
        if !lines.isEmpty || unknown {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 7) {
                        Text(line.region.flag).font(.system(size: 13))
                        Text(line.mark.name(lang))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Tag(text: kindText(line.mark.kind), color: kindColor(line.mark.kind, region: line.region))
                    }
                }
                if unknown { Text(t("no_data_year")).font(.system(size: 11)).foregroundStyle(Theme.inkSoft) }
            }
        }
    }

    private func kindText(_ kind: HolidayMark.Kind) -> String {
        switch kind {
        case .off: return t("kind_off")
        case .workday: return t("kind_workday")
        case .observance: return t("kind_observance")
        }
    }

    private func kindColor(_ kind: HolidayMark.Kind, region: Region) -> Color {
        switch kind {
        case .off: return region == settings.primaryRegion ? Theme.holiday : Theme.region(region)
        case .workday: return Theme.workday
        case .observance: return Theme.inkSoft
        }
    }

    // MARK: Events

    @ViewBuilder
    private var eventRows: some View {
        if !usesSamples && !events.hasAccess {
            Button {
                if events.canAsk { Task { await events.requestAccess() } } else { events.openPrivacySettings() }
            } label: {
                Label(events.canAsk ? t("grant_calendar") : t("calendar_denied"), systemImage: "calendar.badge.exclamationmark")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .padding(.top, 3)
        } else {
            let items = usesSamples ? Samples.events(on: day, today: today, lang) : items
            if items.isEmpty && bills.isEmpty && !isAdding {
                Text(t("no_events")).font(.system(size: 12)).foregroundStyle(Theme.inkSoft).padding(.top, 2)
            }
            ForEach(items) { item in EventRow(item: item, joinTitle: t("join")) }
            if isAdding {
                QuickAddView(day: day, now: now, usesSamples: usesSamples, onDone: { isAdding = false }).padding(.top, 4)
            }
        }
    }

    private var items: [EventItem] {
        events.events(on: day, hidden: settings.hiddenCalendarIDs).enumerated().map { i, e in
            EventItem(id: "\(i)-\(e.calendarItemIdentifier)",
                      title: e.title ?? "",
                      timeText: e.isAllDay ? t("all_day") : "\(Fmt.time(e.startDate))–\(Fmt.time(e.endDate))",
                      color: Color(nsColor: e.calendar?.color ?? .systemGray),
                      joinURL: MeetingLink.find(in: [e.url?.absoluteString, e.location, e.notes]),
                      open: { EventsModel.shared.open(e) })
        }
    }

    // MARK: Colleagues

    private var colleagues: some View {
        VStack(alignment: .leading, spacing: 6) {
            ListHeading(text: t("colleagues"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), alignment: .leading, spacing: 9) {
                ForEach(settings.colleagues) { c in
                    if let city = c.city, let status = c.status(at: now, store: store) {
                        ColleagueClock(city: city, status: status)
                    }
                }
            }
        }
    }
}

/// Half a row: flag, the time there, the city and whether anyone is at work.
private struct ColleagueClock: View {
    let city: City
    let status: ColleagueStatus
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 9) {
            IconTile(color: Theme.inkSoft, text: city.region?.flag ?? "🌐").frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(status.timeString)
                        .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                    if status.dayOffset != 0 {
                        Text(settings.t(status.dayOffset > 0 ? "tomorrow" : "yesterday"))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                (Text(city.name(settings.language)).foregroundStyle(Theme.inkSoft) + Text(" ") + Text(state).foregroundStyle(color))
                    .font(.system(size: 10.5))
                    .minimumScaleFactor(0.85)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var state: String {
        switch status.state {
        case .working: return settings.t("working")
        case .offHours: return settings.t("off_hours")
        case .weekend: return settings.t("weekend")
        case .holiday(let mark): return mark.name(settings.language)
        }
    }

    private var color: Color {
        switch status.state {
        case .working: return Theme.working
        case .offHours, .weekend: return Theme.inkSoft
        case .holiday(let mark): return Theme.region(mark.region)
        }
    }
}

/// One event row's content, shared by real events and the sample rows in screenshots.
struct EventItem: Identifiable {
    let id: String
    let title: String
    let timeText: String
    let color: Color
    let joinURL: URL?
    let open: () -> Void
}

struct EventRow: View {
    let item: EventItem
    let joinTitle: String

    var body: some View {
        ListRow(title: item.title, subtitle: item.timeText, action: item.open) {
            IconTile(color: item.color, systemName: item.joinURL == nil ? "calendar" : "video.fill")
        } trailing: {
            if let url = item.joinURL { SolidButton(title: joinTitle) { NSWorkspace.shared.open(url) } }
        }
    }
}

/// Inline "new event" form, saved to the default calendar.
struct QuickAddView: View {
    let day: YMD
    /// Among samples nothing is written to the real calendar.
    let usesSamples: Bool
    let onDone: () -> Void
    @ObservedObject private var settings = AppSettings.shared
    @State private var title = ""
    @State private var time: Date
    @State private var allDay = false
    @State private var error: String?
    @FocusState private var focused: Bool

    init(day: YMD, now: Date, usesSamples: Bool, onDone: @escaping () -> Void) {
        self.day = day
        self.usesSamples = usesSamples
        self.onDone = onDone
        // Today: the next whole hour. Other days: 09:00.
        let start: Date
        if day == YMD(date: now) {
            start = Date(timeIntervalSince1970: ((now.timeIntervalSince1970 / 3600).rounded(.down) + 1) * 3600)
        } else {
            start = day.start().addingTimeInterval(9 * 3600)
        }
        _time = State(initialValue: start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(settings.t("title_placeholder"), text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused($focused)
                .onSubmit(save)
            HStack(spacing: 8) {
                Toggle(settings.t("all_day"), isOn: $allDay).toggleStyle(.checkbox).font(.system(size: 11.5))
                if !allDay {
                    DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .frame(width: 70)
                }
                Spacer()
                Button(settings.t("cancel"), action: onDone).buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.inkSoft)
                SolidButton(title: settings.t("save"), disabled: title.trimmingCharacters(in: .whitespaces).isEmpty, action: save)
            }
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.holiday)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.chip))
        .onAppear { focused = true }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        guard !usesSamples else { return onDone() }
        // Keep the picked time of day but on the selected date.
        var cal = Calendar.current
        cal.timeZone = .current
        let hm = cal.dateComponents([.hour, .minute], from: time)
        let start = allDay ? day.start() : day.start().addingTimeInterval(Double((hm.hour ?? 9) * 3600 + (hm.minute ?? 0) * 60))
        do {
            try EventsModel.shared.addEvent(title: name, start: start, allDay: allDay)
            onDone()
        } catch {
            self.error = String(format: settings.t("save_failed"), error.localizedDescription)
        }
    }
}

/// What the screenshots show instead of anyone's real calendar and subscriptions.
@MainActor
enum Samples {
    static func eventDays(_ days: [YMD], today: YMD) -> Set<YMD> {
        Set(days.filter { !$0.isWeekend && ($0.day % 3 == 0 || $0 == today) })
    }

    static func events(on day: YMD, today: YMD, _ lang: AppLanguage) -> [EventItem] {
        guard eventDays([day], today: today).contains(day) else { return [] }
        let titles: [AppLanguage: [String]] = [
            .zh: ["产品周会", "和东京团队对齐"],
            .en: ["Weekly product sync", "Align with Tokyo team"],
            .ja: ["プロダクト定例", "東京チームと打ち合わせ"],
        ]
        let names = titles[lang] ?? titles[.en]!
        return [
            EventItem(id: "a", title: names[0], timeText: "10:00–11:00", color: .blue,
                      joinURL: URL(string: "https://meet.google.com/abc"), open: {}),
            EventItem(id: "b", title: names[1], timeText: "16:00–16:30", color: .purple, joinURL: nil, open: {}),
        ]
    }

    /// Six charged in the month before `day` and every month since.
    static func subscriptions(around day: YMD) -> [Subscription] {
        let month = day.month(offset: -1)
        let list = [("notion", "12.00", 2), ("icloud", "2.99", 6), ("spotify", "12.99", 18),
                    ("chatgpt", "20.00", 21), ("figma", "16.00", 24), ("netflix", "17.99", 28)]
        let lang = AppSettings.shared.language
        return list.enumerated().map { i, s in
            // Fixed ids, so the icons are tilted the same way in every screenshot.
            Subscription(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012X", i))!,
                         name: ServiceCatalog.find(s.0)?.name(lang) ?? s.0, serviceID: s.0, amount: Decimal(string: s.1)!,
                         currency: "USD", firstCharge: YMD(month.year, month.month, s.2), remindDaysBefore: 1)
        }
    }
}

import SwiftUI
import CalendarCore

enum PopoverTab: String { case calendar, subscriptions }

/// Fixed sizes, so the turning pages can be drawn exactly over the one on the calendar.
enum PopoverLayout {
    static let width: CGFloat = 352
    /// Wide enough for a page to swing out a little as it turns.
    static let margin: CGFloat = 18
    static let topBar: CGFloat = 48
    static let figure: CGFloat = 94
    /// The top left corner of the page.
    static let pageOrigin = CGPoint(x: margin, y: topBar + figure + SpiralRings.above)
    /// Everything down to a little below the calendar, where the turning page's shadow ends.
    static let stage = CGSize(width: width, height: pageOrigin.y + CalendarPage.size.height + 40)

    /// How tall the list may be: less on small screens, so the whole drop-down fits under the menu bar.
    @MainActor static var list: ClosedRange<CGFloat> {
        let above = pageOrigin.y + CalendarPage.size.height + PageStack.depth
        let room = (NSScreen.main?.visibleFrame.height ?? 900) - above - 12
        return 132...min(max(room, 132), 250)
    }
}

/// What drops down from the menu bar: a big figure, the wall calendar and a list, for either the days or the subscriptions.
struct PopoverView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var clock = Clock.shared
    @ObservedObject private var events = EventsModel.shared
    @ObservedObject private var subscriptions: SubscriptionsModel
    @StateObject private var turner: PageTurner
    @AppStorage("popoverTab") private var tab = PopoverTab.calendar
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isSnapshot) private var isSnapshot
    private let store = HolidayStore.shared
    /// Screenshots are of a given day, with sample events and subscriptions.
    private let fixedDay: YMD?

    @State private var selected: YMD
    /// The day the figure and the list are about. Catches up with `selected` once the page is over.
    @State private var shown: YMD
    @State private var isAddingEvent = false
    /// The day whose charges are listed instead of the month's.
    @State private var highlighted: YMD?
    /// How often it has been closed. The list starts again at its natural height each time.
    @State private var closings = 0

    /// `page` is the month on the calendar, if it isn't that of the day.
    @MainActor
    init(subscriptions: SubscriptionsModel? = nil, fixedDay: YMD? = nil, page: YMD? = nil) {
        self.subscriptions = subscriptions ?? .shared
        self.fixedDay = fixedDay
        let day = fixedDay ?? YMD(date: Date())
        _turner = StateObject(wrappedValue: PageTurner(month: page ?? day.month(offset: 0)))
        _selected = State(initialValue: day)
        _shown = State(initialValue: day)
    }

    private var lang: AppLanguage { settings.language }
    private var today: YMD { fixedDay ?? YMD(date: clock.now) }
    private func t(_ key: String) -> String { settings.t(key) }

    var body: some View {
        // Touch these so the view refreshes when data changes.
        let _ = settings.holidayRevision
        let _ = events.revision
        let isEditing = subscriptions.draft != nil

        main
            .opacity(isEditing ? 0 : 1)
            .allowsHitTesting(!isEditing)
            .accessibilityHidden(isEditing)
            .overlay {
                if let draft = subscriptions.draft {
                    // Its own form each time: opened again while the last one still slides away, SwiftUI would bring that one
                    // back, with half a deletion in it.
                    SubscriptionEditor(model: subscriptions, initial: draft, today: today)
                        .id(draft.id)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: PopoverLayout.width)
            .background(Theme.surface)
            .animation(.snappy(duration: 0.28), value: isEditing)
            .onChange(of: colorScheme) { turner.finish() }
            .onChange(of: subscriptions.all) { old, now in
                guard let day = highlighted else { return }
                // Nothing left on that day, or the change was on another one: back to the whole month, where it shows.
                let bills = Ledger.bills(now, from: day, through: day)
                if bills.isEmpty || bills == Ledger.bills(old, from: day, through: day) { highlighted = nil }
            }
            .background { if !isSnapshot { WindowWatcher(opened: opened, closed: closed).accessibilityHidden(true) } }
    }

    private var main: some View {
        VStack(spacing: 0) {
            topBar.frame(height: PopoverLayout.topBar)
            figure
                .frame(height: PopoverLayout.figure, alignment: .top)
                .frame(maxWidth: .infinity)
            calendar.padding(.top, SpiralRings.above)
            ListArea(limits: PopoverLayout.list) {
                list
                    .padding(.horizontal, PopoverLayout.margin + 2)
                    .padding(.top, 16)
                    .padding(.bottom, 14)
            }
            .id(closings)
        }
        .overlay(alignment: .topLeading) {
            if !isSnapshot {
                FlipStage(turner: turner, pageOrigin: PopoverLayout.pageOrigin)
                    .frame(width: PopoverLayout.stage.width, height: PopoverLayout.stage.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func opened() {
        guard fixedDay == nil else { return }
        startAgain()
        events.refreshStatus()
        if tab == .calendar, events.canAsk { Task { await events.requestAccess() } }
        subscriptions.loadIcons()
        Task { await subscriptions.refreshRates() }
    }

    private func closed() {
        guard fixedDay == nil else { return }
        // Already now, so that it opens on today from the first frame.
        startAgain()
        closings += 1
    }

    /// Back to today, unless an event is half typed in: looking something up in another app closes the drop-down.
    private func startAgain() {
        guard !isAddingEvent else { return turner.finish() }
        selected = today
        shown = today
        highlighted = nil
        turner.jump(to: today.month(offset: 0))
    }

    // MARK: Top bar

    private var topBar: some View {
        ZStack {
            HStack(spacing: 6) {
                moreMenu
                appearanceButton
                Spacer()
                RoundButton(systemName: "plus", solid: true, help: t(tab == .calendar ? "new_event" : "add_subscription"), action: add)
            }
            SegmentedPill(options: [(PopoverTab.calendar, t("tab_calendar")), (.subscriptions, t("tab_subscriptions"))],
                          selection: Binding(get: { tab }, set: show), fontSize: 12)
        }
        .padding(.horizontal, PopoverLayout.margin - 2)
    }

    private var appearanceButton: some View {
        // Use the effective scheme so the first click also works in System mode.
        let dark = colorScheme == .dark
        return RoundButton(systemName: dark ? "sun.max" : "moon",
                           help: t(dark ? "switch_light" : "switch_dark")) {
            settings.appearance = dark ? .light : .dark
        }
        .contextMenu {
            Picker(t("appearance"), selection: $settings.appearance) {
                ForEach(Appearance.allCases) { Text(t("appearance_\($0.rawValue)")).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }

    @ViewBuilder
    private var moreMenu: some View {
        if isSnapshot {
            RoundIcon(systemName: "gearshape")
        } else {
            Menu {
                Button(t("settings_menu")) { SettingsWindow.show() }
                Button(t("open_calendar")) { EventsModel.shared.openCalendarApp() }
                if Updater.isConfigured {
                    Button(t("check_updates")) { Updater.shared.checkForUpdates() }
                }
                Divider()
                Button(t("quit_app")) { NSApp.terminate(nil) }
            } label: {
                RoundIcon(systemName: "gearshape")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(t("more"))
            .accessibilityLabel(t("more"))
        }
    }

    private func show(_ next: PopoverTab) {
        turner.finish()
        tab = next
        highlighted = nil
        isAddingEvent = false
    }

    private func add() {
        switch tab {
        case .calendar:
            if events.hasAccess || fixedDay != nil {
                isAddingEvent = true
            } else if events.canAsk {
                Task {
                    await events.requestAccess()
                    if events.hasAccess { isAddingEvent = true }
                }
            } else {
                events.openPrivacySettings()
            }
        case .subscriptions:
            subscriptions.startAdding(on: highlighted ?? today)
        }
    }

    // MARK: The big figure

    @ViewBuilder
    private var figure: some View {
        switch tab {
        case .calendar:
            DayFigure(day: shown, today: today)
        case .subscriptions:
            SpendingFigure(model: subscriptions, month: shown.month(offset: 0), today: today)
        }
    }

    // MARK: The calendar

    private var calendar: some View {
        ZStack(alignment: .top) {
            PageStack().accessibilityHidden(true)
            CalendarPage(content: content(turner.month, selected: selected), actions: .init(
                turn: { turn(to: turner.goal.month(offset: $0)) },
                today: { turn(to: today.month(offset: 0)) },
                pick: pick,
                hint: hint,
                label: label,
                previous: t("previous_month"),
                next: t("next_month")
            ))
            .id("\(tab.rawValue) \(turner.month)")
            .transition(.opacity)
            SpiralRings().offset(y: -SpiralRings.above).accessibilityHidden(true)
        }
        .frame(width: CalendarPage.size.width, height: CalendarPage.size.height + PageStack.depth, alignment: .top)
    }

    func content(_ month: YMD, selected: YMD) -> PageContent {
        let days = MonthGrid.wholeWeeks(year: month.year, month: month.month, firstWeekday: settings.firstWeekday)
        let bills = Dictionary(grouping: Ledger.bills(subscriptions.all, from: days[0], through: days[days.count - 1]), by: \.day)
        let cells: [PageContent.Cell]
        switch tab {
        case .calendar:
            var marked = fixedDay != nil ? Samples.eventDays(days, today: today) : events.daysWithEvents(days, hidden: settings.hiddenCalendarIDs)
            if settings.billsOnCalendar { marked.formUnion(bills.keys) }
            cells = days.map { day in
                .init(day: day, inMonth: day.month == month.month, isToday: day == today, isSelected: day == selected,
                      face: .day(DayInfoBuilder.info(day, settings: settings, store: store, hasEvents: marked.contains(day))))
            }
        case .subscriptions:
            cells = days.map { day in
                let inMonth = day.month == month.month
                // Days either side of the month stay plain numbers: their charges belong to the other page.
                return .init(day: day, inMonth: inMonth, isToday: day == today, isSelected: day == highlighted,
                             face: .bills(inMonth ? bills[day] ?? [] : [], paid: day < today))
            }
        }
        var note: String?
        if tab == .calendar, settings.lunarVisible {
            let middle = LunarCache.shared.day(YMD(month.year, month.month, 15))
            note = "\(middle.yearGanZhi)\(middle.zodiac)年"
        }
        return PageContent(month: month, title: Fmt.monthName(month, lang), year: String(month.year), note: note,
                           weekdays: Fmt.weekdayHeaders(firstWeekday: settings.firstWeekday, lang), cells: cells,
                           todayTitle: month == today.month(offset: 0) ? nil : t("today"))
    }

    /// Turns the page, moving the selection to `day`, or to today or the 1st.
    private func turn(to month: YMD, select day: YMD? = nil) {
        let next = day ?? (today.month(offset: 0) == month ? today : month)
        let before = selected
        isAddingEvent = false
        highlighted = nil
        turner.turn(to: month, dark: colorScheme == .dark, picture: { page, scale in
            PagePicture.render(content(page, selected: page == month ? next : before), scale: scale, dark: colorScheme == .dark)
        }, settled: {
            withAnimation(.snappy(duration: 0.5)) { shown = selected }
        })
        selected = next
        if turner.goal == turner.month { withAnimation(.snappy(duration: 0.3)) { shown = next } }
    }

    private func pick(_ cell: PageContent.Cell) {
        // The page lying there is about to be covered by the one that was asked for.
        guard !turner.isGoingBack else { return }
        if !cell.inMonth { return turn(to: cell.day.month(offset: 0), select: cell.day) }
        switch cell.face {
        case .day:
            selected = cell.day
            isAddingEvent = false
            withAnimation(.snappy(duration: 0.3)) { shown = cell.day }
        case .bills(let bills, _):
            if bills.isEmpty {
                subscriptions.startAdding(on: cell.day)
            } else {
                // What is charged that day, with a way to add another.
                withAnimation(.snappy(duration: 0.25)) { highlighted = highlighted == cell.day ? nil : cell.day }
            }
        }
    }

    private func hint(_ cell: PageContent.Cell) -> String {
        guard case .bills(let bills, _) = cell.face else { return "" }
        if bills.isEmpty { return t("add_subscription") }
        return bills.map { "\($0.subscription.name)  \(Money.text($0.subscription.amount, $0.subscription.currency, main: settings.currency))" }
            .joined(separator: "\n")
    }

    private func label(_ cell: PageContent.Cell) -> String {
        let date = "\(Fmt.longDate(cell.day, lang)) \(Fmt.weekday(cell.day, lang))"
        switch cell.face {
        case .day(let info): return [date, info.subtitle, info.badge?.text ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        case .bills(let bills, _): return bills.isEmpty ? date : "\(date)\n\(hint(cell))"
        }
    }

    // MARK: The list

    @ViewBuilder
    private var list: some View {
        switch tab {
        case .calendar:
            DayList(day: shown, today: today, now: fixedDay.map { $0.start().addingTimeInterval(10.5 * 3600) } ?? clock.now,
                    usesSamples: fixedDay != nil, subscriptions: subscriptions, isAdding: $isAddingEvent)
                .id(shown)
                .transition(.opacity)
        case .subscriptions:
            SubscriptionList(model: subscriptions, month: shown.month(offset: 0), today: today, day: $highlighted)
                .transition(.opacity)
        }
    }
}

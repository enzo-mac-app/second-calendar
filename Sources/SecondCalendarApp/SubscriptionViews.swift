import SwiftUI
import CalendarCore

/// What a month costs: what is still to come this month, or everything in any other month.
struct SpendingFigure: View {
    @ObservedObject var model: SubscriptionsModel
    let month: YMD
    let today: YMD
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        let isThisMonth = month == today.month(offset: 0)
        let bills = Ledger.bills(model.all, inMonthOf: month)
        let ahead = bills.filter { $0.day >= today }
        let counted = isThisMonth && !ahead.isEmpty ? ahead : bills
        let kind: Fmt.Spending = isThisMonth ? (ahead.isEmpty ? .allPaid : .remaining) : (month > today ? .planned : .spent)
        let total = Ledger.total(counted, in: settings.currency, rates: model.rates)
        let whole = Ledger.total(bills, in: settings.currency, rates: model.rates)

        VStack(spacing: 4) {
            Text(Money.text(total.amount, settings.currency, main: settings.currency))
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: NSDecimalNumber(decimal: total.amount).doubleValue))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(caption(Fmt.spending(kind, count: counted.count, month: month, isThisMonth: isThisMonth, settings.language),
                         whole: whole, showsWhole: counted.count < bills.count))
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.inkSoft)
                .contentTransition(.opacity)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, PopoverLayout.margin)
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    /// With part of the month paid already, what the whole month comes to is worth saying too.
    private func caption(_ counted: String, whole: Ledger.Total, showsWhole: Bool) -> String {
        var text = counted
        if showsWhole {
            text += " · " + String(format: settings.t("month_total"), Money.text(whole.amount, settings.currency, main: settings.currency))
        }
        if !whole.missing.isEmpty {
            text += " · " + String(format: settings.t("no_rate"), whole.missing.joined(separator: ", "))
        } else if whole.isConverted {
            text += " · " + settings.t("converted")
        }
        return text
    }
}

/// One charge: icon, name, a line of text and the price.
struct BillRow: View {
    let bill: Bill
    let isPaid: Bool
    let subtitle: String
    let action: () -> Void
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        ListRow(title: bill.subscription.name, subtitle: subtitle, action: action) {
            SubscriptionTile(bill.subscription).shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
        } trailing: {
            HStack(spacing: 4) {
                if isPaid {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.working)
                }
                PriceText(subscription: bill.subscription)
            }
        }
        .opacity(isPaid ? 0.55 : 1)
    }
}

struct PriceText: View {
    let subscription: Subscription
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Text(Money.text(subscription.amount, subscription.currency, main: settings.currency))
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.ink)
    }
}

/// Under the calendar: the month's charges, one day's, or every subscription.
struct SubscriptionList: View {
    @ObservedObject var model: SubscriptionsModel
    let month: YMD
    let today: YMD
    /// Only what is charged on this day.
    @Binding var day: YMD?
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.isSnapshot) private var isSnapshot
    @AppStorage("subscriptionsShowAll") private var showsAll = false

    private var lang: AppLanguage { settings.language }
    private func t(_ key: String) -> String { settings.t(key) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let problem = model.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Theme.holiday).fixedSize(horizontal: false, vertical: true)
            }
            if model.all.isEmpty {
                empty
            } else if let day {
                dayHeading(day)
                dayBills(day)
            } else {
                heading
                if showsAll { everything } else { bills }
            }
        }
    }

    // MARK: Heading

    private var heading: some View {
        HStack(spacing: 14) {
            tabButton(t("bills"), all: false)
            tabButton("\(t("all_subscriptions")) \(model.all.count)", all: true)
            Spacer()
            if isSnapshot { sortLabel } else {
                Menu {
                    Picker("", selection: $settings.billSort) {
                        ForEach(BillSort.allCases) { Text(t("sort_\($0.rawValue)")).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                } label: { sortLabel }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .padding(.bottom, 2)
    }

    private func tabButton(_ title: String, all: Bool) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { showsAll = all } } label: {
            Text(title)
                .font(.system(size: 13, weight: showsAll == all ? .semibold : .medium))
                .foregroundStyle(showsAll == all ? Theme.ink : Theme.inkSoft)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(showsAll == all ? .isSelected : [])
    }

    private var sortLabel: some View {
        pill(t("sort_\(settings.billSort.rawValue)"), systemName: "chevron.down")
    }

    private func pill(_ title: String, systemName: String) -> some View {
        HStack(spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium))
            Image(systemName: systemName).font(.system(size: 7.5, weight: .bold)).accessibilityHidden(true)
        }
        .foregroundStyle(Theme.inkSoft)
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(Capsule().fill(Theme.chip))
        .contentShape(Capsule())
    }

    // MARK: This month

    @ViewBuilder
    private var bills: some View {
        let all = sorted(Ledger.bills(model.all, inMonthOf: month))
        // What's still to come first, like a to-do list.
        let ahead = all.filter { $0.day >= today }, paid = all.filter { $0.day < today }
        if all.isEmpty {
            Text(t("nothing_this_month")).font(.system(size: 12)).foregroundStyle(Theme.inkSoft).padding(.top, 4)
        }
        ForEach(ahead + paid) { bill in
            BillRow(bill: bill, isPaid: bill.day < today, subtitle: Fmt.relativeDate(bill.day, today: today, lang)) {
                model.startEditing(bill.subscription)
            }
        }
    }

    // MARK: One day

    private func dayHeading(_ day: YMD) -> some View {
        HStack(spacing: 6) {
            Text(Fmt.longDate(day, lang)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(Fmt.weekday(day, lang)).font(.system(size: 11.5)).foregroundStyle(Theme.inkSoft)
            Spacer()
            Button { withAnimation(.snappy(duration: 0.25)) { self.day = nil } } label: { pill(t("whole_month"), systemName: "xmark") }
                .buttonStyle(.plain)
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func dayBills(_ day: YMD) -> some View {
        ForEach(sorted(Ledger.bills(model.all, from: day, through: day))) { bill in
            BillRow(bill: bill, isPaid: day < today, subtitle: subtitle(bill.subscription)) { model.startEditing(bill.subscription) }
        }
        ListRow(title: t("add_another"), subtitle: String(format: t("charged_on"), Fmt.longDate(day, lang)), action: { model.startAdding(on: day) }) {
            IconTile(color: Theme.inkSoft, systemName: "plus")
        } trailing: { EmptyView() }
    }

    private func sorted(_ bills: [Bill]) -> [Bill] {
        switch settings.billSort {
        case .date: return bills
        case .amount: return bills.sorted { value($0.subscription) > value($1.subscription) }
        case .name: return bills.sorted { $0.subscription.name.localizedStandardCompare($1.subscription.name) == .orderedAscending }
        }
    }

    /// The price in the main currency, so different currencies can be compared.
    private func value(_ s: Subscription, _ amount: Decimal? = nil) -> Decimal {
        model.rates.convert(amount ?? s.amount, from: s.currency, to: settings.currency) ?? amount ?? s.amount
    }

    // MARK: All

    @ViewBuilder
    private var everything: some View {
        ForEach(sortedAll) { s in
            ListRow(title: s.name, subtitle: subtitle(s), action: { model.startEditing(s) }) {
                SubscriptionTile(s).shadow(color: .black.opacity(0.1), radius: 1.5, y: 1).saturation(s.isStopped ? 0 : 1)
            } trailing: {
                PriceText(subscription: s)
            }
            .opacity(s.isStopped ? 0.5 : 1)
        }
        let yearly = Ledger.yearly(model.all, in: settings.currency, rates: model.rates)
        if yearly.amount > 0 {
            Text(String(format: t("average"), money(yearly.amount / 12), money(yearly.amount)))
                .font(.system(size: 11))
                .foregroundStyle(Theme.inkSoft)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
        }
    }

    private func money(_ amount: Decimal) -> String { Money.text(amount, settings.currency, main: settings.currency) }

    private func subtitle(_ s: Subscription) -> String {
        let cycle = Fmt.cycle(s.cycle, lang)
        if let stop = s.stoppedOn { return "\(cycle) · " + String(format: t("stopped_since"), Fmt.shortDate(stop, lang)) }
        guard let next = s.nextCharge(onOrAfter: today) else { return cycle }
        return "\(cycle) · " + String(format: t("next_charge"), Fmt.dateWithYear(next, today: today, lang))
    }

    /// Stopped ones last.
    private var sortedAll: [Subscription] {
        let list: [Subscription]
        switch settings.billSort {
        case .date:
            list = model.all.sorted {
                ($0.nextCharge(onOrAfter: today) ?? $0.firstCharge, $0.name) < ($1.nextCharge(onOrAfter: today) ?? $1.firstCharge, $1.name)
            }
        case .amount: list = model.all.sorted { value($0, $0.yearlyAmount) > value($1, $1.yearlyAmount) }
        case .name: list = model.all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return list.filter { !$0.isStopped } + list.filter(\.isStopped)
    }

    // MARK: Nothing yet

    private var empty: some View {
        VStack(spacing: 10) {
            HStack(spacing: -7) {
                ForEach(Array(ServiceCatalog.suggestions(for: settings.primaryRegion).prefix(5).enumerated()), id: \.offset) { i, service in
                    ServiceTile(service, size: 34)
                        .shadow(color: .black.opacity(0.16), radius: 2.5, y: 1.5)
                        .rotationEffect(.degrees([-8, 5, -3, 7, -5][i]))
                }
            }
            .padding(.top, 2)
            Text(t("empty_title")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(t("empty_text"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            SolidButton(title: t("add_subscription")) { model.startAdding(on: today) }
        }
        .frame(maxWidth: .infinity)
    }
}

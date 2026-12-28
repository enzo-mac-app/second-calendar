import Foundation

/// How often something is charged: every `count` weeks, months or years.
public struct BillingCycle: Codable, Hashable, Sendable {
    public enum Unit: String, Codable, CaseIterable, Sendable { case week, month, year }
    public var unit: Unit
    public var count: Int

    public init(_ unit: Unit, _ count: Int = 1) {
        self.unit = unit
        self.count = min(max(1, count), 1000)
    }

    /// The file can be edited by hand, so the number is checked here too.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try values.decode(Unit.self, forKey: .unit), try values.decode(Int.self, forKey: .count))
    }

    public static let weekly = BillingCycle(.week)
    public static let monthly = BillingCycle(.month)
    public static let quarterly = BillingCycle(.month, 3)
    public static let halfYearly = BillingCycle(.month, 6)
    public static let yearly = BillingCycle(.year)
    /// The ones offered in the editor.
    public static let presets: [BillingCycle] = [.weekly, .monthly, .quarterly, .halfYearly, .yearly]

    /// How many times a year it is charged, on average.
    public var timesPerYear: Double {
        switch unit {
        case .week: return 365.2425 / 7 / Double(count)
        case .month: return 12 / Double(count)
        case .year: return 1 / Double(count)
        }
    }
}

/// Something you pay for again and again.
public struct Subscription: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// A built-in service (ServiceCatalog), for its icon. Nil for anything else.
    public var serviceID: String?
    /// Where the icon of anything else comes from, "example.org" (see Website).
    public var website: String?
    /// Which palette colour the letter tile gets when there is no icon.
    public var colorIndex: Int
    /// The price of one billing period, in `currency` (ISO 4217).
    public var amount: Decimal
    public var currency: String
    public var cycle: BillingCycle
    /// A day it was, or will be, charged. Later charges are counted from here; nothing is
    /// assumed about the time before it.
    public var firstCharge: YMD
    /// Remind this many days before each charge (0 = on the day). Nil = no reminder.
    public var remindDaysBefore: Int?
    /// Set when the subscription is stopped: no charges on or after this day, earlier ones stay.
    public var stoppedOn: YMD?

    public init(id: UUID = UUID(), name: String, serviceID: String? = nil, website: String? = nil, colorIndex: Int = 0, amount: Decimal,
                currency: String, cycle: BillingCycle = .monthly, firstCharge: YMD, remindDaysBefore: Int? = nil,
                stoppedOn: YMD? = nil) {
        self.id = id
        self.name = name
        self.serviceID = serviceID
        self.website = website
        self.colorIndex = colorIndex
        self.amount = amount
        self.currency = currency
        self.cycle = cycle
        self.firstCharge = firstCharge
        self.remindDaysBefore = remindDaysBefore
        self.stoppedOn = stoppedOn
    }

    public var isStopped: Bool { stoppedOn != nil }
    public var site: Website? { website.flatMap(Website.init) }

    /// Charge number `n` (0 = the first). Always counted from the first charge, so one on the 31st
    /// falls on the last day of a shorter month and is back on the 31st the month after.
    func charge(_ n: Int) -> YMD {
        switch cycle.unit {
        case .week: return firstCharge.adding(days: 7 * cycle.count * n)
        case .month: return firstCharge.adding(months: cycle.count * n)
        case .year: return firstCharge.adding(months: 12 * cycle.count * n)
        }
    }

    /// The first charge number on or after `day`, ignoring `stoppedOn`.
    private func index(onOrAfter day: YMD) -> Int {
        guard day > firstCharge else { return 0 }
        var n: Int
        switch cycle.unit {
        case .week:
            n = firstCharge.days(until: day) / (7 * cycle.count)
        case .month, .year:
            let months = (day.year - firstCharge.year) * 12 + day.month - firstCharge.month
            n = months / (cycle.count * (cycle.unit == .year ? 12 : 1))
        }
        while charge(n) < day { n += 1 }
        return n
    }

    /// Every charge from `first` through `last`, both included.
    public func charges(from first: YMD, through last: YMD) -> [YMD] {
        var out: [YMD] = []
        var n = index(onOrAfter: first)
        while true {
            let day = charge(n)
            if day > last { break }
            if let stop = stoppedOn, day >= stop { break }
            out.append(day)
            n += 1
        }
        return out
    }

    /// The next charge on or after `day`, or nil once stopped.
    public func nextCharge(onOrAfter day: YMD) -> YMD? {
        let next = charge(index(onOrAfter: day))
        if let stop = stoppedOn, next >= stop { return nil }
        return next
    }

    /// What it costs a year, in its own currency.
    public var yearlyAmount: Decimal { amount * Decimal(cycle.timesPerYear) }
}

/// One charge on one day.
public struct Bill: Hashable, Identifiable, Sendable {
    public let subscription: Subscription
    public let day: YMD
    public var id: String { "\(subscription.id.uuidString)-\(day)" }

    public init(subscription: Subscription, day: YMD) {
        self.subscription = subscription
        self.day = day
    }
}

/// Sums over subscriptions, in one currency.
public enum Ledger {
    public struct Total: Equatable, Sendable {
        public var amount: Decimal = 0
        /// Some of it was in another currency, so the sum depends on exchange rates.
        public var isConverted = false
        /// Currencies we have no rate for; their charges are not in `amount`.
        public var missing: [String] = []
    }

    public static func bills(_ subscriptions: [Subscription], from first: YMD, through last: YMD) -> [Bill] {
        subscriptions
            .flatMap { s in s.charges(from: first, through: last).map { Bill(subscription: s, day: $0) } }
            .sorted { ($0.day, $0.subscription.name.lowercased(), $0.id) < ($1.day, $1.subscription.name.lowercased(), $1.id) }
    }

    /// Every charge in the month `day` falls in.
    public static func bills(_ subscriptions: [Subscription], inMonthOf day: YMD) -> [Bill] {
        let last = YMD(day.year, day.month, YMD.daysInMonth(year: day.year, month: day.month))
        return bills(subscriptions, from: YMD(day.year, day.month, 1), through: last)
    }

    public static func total(_ amounts: [(amount: Decimal, currency: String)], in currency: String, rates: ExchangeRates) -> Total {
        var out = Total()
        for (amount, code) in amounts {
            if code == currency {
                out.amount += amount
            } else if let converted = rates.convert(amount, from: code, to: currency) {
                out.amount += converted
                out.isConverted = true
            } else if !out.missing.contains(code) {
                out.missing.append(code)
            }
        }
        return out
    }

    public static func total(_ bills: [Bill], in currency: String, rates: ExchangeRates) -> Total {
        total(bills.map { ($0.subscription.amount, $0.subscription.currency) }, in: currency, rates: rates)
    }

    /// What everything that's still running costs a year.
    public static func yearly(_ subscriptions: [Subscription], in currency: String, rates: ExchangeRates) -> Total {
        total(subscriptions.filter { !$0.isStopped }.map { ($0.yearlyAmount, $0.currency) }, in: currency, rates: rates)
    }
}

/// Something to say about a charge some days before it.
public struct BillReminder: Equatable, Sendable {
    public let bill: Bill
    /// The day to say it.
    public let day: YMD
    /// How many days before the charge that is; 0 = on the day itself.
    public let daysBefore: Int
}

extension Ledger {
    /// The reminders that are due from `first` through `last`, the earliest first.
    public static func reminders(_ subscriptions: [Subscription], from first: YMD, through last: YMD) -> [BillReminder] {
        subscriptions.flatMap { s -> [BillReminder] in
            guard let before = s.remindDaysBefore, before >= 0 else { return [] }
            return s.charges(from: first.adding(days: before), through: last.adding(days: before)).map {
                BillReminder(bill: Bill(subscription: s, day: $0), day: $0.adding(days: -before), daysBefore: before)
            }
        }
        .sorted { ($0.day, $0.bill.id) < ($1.day, $1.bill.id) }
    }
}

/// The subscriptions file: `~/Library/Application Support/SecondCalendar/subscriptions.json`.
/// Plain JSON with readable dates, so it can be backed up or edited by hand.
public struct SubscriptionFile: Codable, Equatable, Sendable {
    public var version = 1
    public var subscriptions: [Subscription]

    public init(subscriptions: [Subscription]) { self.subscriptions = subscriptions }

    public static func decode(_ data: Data) throws -> SubscriptionFile {
        try JSONDecoder().decode(SubscriptionFile.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

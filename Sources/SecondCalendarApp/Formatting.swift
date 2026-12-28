import Foundation
import CalendarCore

/// Date text in the app's language (not the system's).
enum Fmt {
    private static var cache: [String: DateFormatter] = [:]

    private static func formatter(_ template: String, _ lang: AppLanguage) -> DateFormatter {
        let key = "\(lang.rawValue)|\(template)|\(TimeZone.current.identifier)"
        if let f = cache[key] { return f }
        let f = DateFormatter()
        f.locale = lang.locale
        f.timeZone = .current
        f.setLocalizedDateFormatFromTemplate(template)
        cache[key] = f
        return f
    }

    /// 11月 / November
    static func monthName(_ day: YMD, _ lang: AppLanguage) -> String {
        lang == .en ? formatter("LLLL", lang).string(from: day.noon()) : "\(day.month)月"
    }

    /// 11月26日 / November 26
    static func longDate(_ day: YMD, _ lang: AppLanguage) -> String {
        formatter("MMMMd", lang).string(from: day.noon())
    }

    /// 星期四 / Thursday / 木曜日
    static func weekday(_ day: YMD, _ lang: AppLanguage) -> String {
        formatter("EEEE", lang).string(from: day.noon())
    }

    /// 1月18日 / Jan 18, with the year once that isn't obvious.
    static func dateWithYear(_ day: YMD, today: YMD, _ lang: AppLanguage) -> String {
        day.year == today.year || abs(today.days(until: day)) < 180
            ? shortDate(day, lang) : formatter("yMMMd", lang).string(from: day.noon())
    }

    /// 明天 · 1月18日 / Mon · Jan 18.
    static func relativeDate(_ day: YMD, today: YMD, _ lang: AppLanguage) -> String {
        let date = dateWithYear(day, today: today, lang)
        switch today.days(until: day) {
        case 0: return "\(L10n.t("charged_today", lang)) · \(date)"
        case 1: return "\(capitalized(L10n.t("tomorrow", lang))) · \(date)"
        case -1: return "\(capitalized(L10n.t("yesterday", lang))) · \(date)"
        default: return "\(lang == .ja ? weekday(day, lang) : shortWeekday(day, lang)) · \(date)"
        }
    }

    private static func capitalized(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    /// 4 天后 / in 4 days / 4日後, 昨天, 3 天前 ….
    static func distance(_ day: YMD, from today: YMD, _ lang: AppLanguage) -> String {
        let n = today.days(until: day)
        switch n {
        case 0: return L10n.t("today", lang)
        case 1: return capitalized(L10n.t("tomorrow", lang))
        case -1: return capitalized(L10n.t("yesterday", lang))
        default: return String(format: L10n.t(n > 0 ? "days_ahead" : "days_ago", lang), abs(n))
        }
    }

    /// 11月23日 / Nov 23
    static func shortDate(_ day: YMD, _ lang: AppLanguage) -> String {
        formatter("MMMd", lang).string(from: day.noon())
    }

    /// 周一 / Mon / 月
    static func shortWeekday(_ day: YMD, _ lang: AppLanguage) -> String {
        formatter("EEE", lang).string(from: day.noon())
    }

    static func time(_ date: Date) -> String {
        let f = formatter("HHmm", .zh)
        return f.string(from: date)
    }

    /// Column headings: 一 二 三 … / Sun Mon … / 日 月 火 …, in display order.
    static func weekdayHeaders(firstWeekday: Int, _ lang: AppLanguage) -> [String] {
        let f = DateFormatter()
        f.locale = lang.locale
        let symbols = (lang == .en ? f.shortStandaloneWeekdaySymbols : f.veryShortStandaloneWeekdaySymbols) ?? []
        return MonthGrid.weekdayOrder(firstWeekday: firstWeekday).map { symbols.indices.contains($0 - 1) ? symbols[$0 - 1] : "" }
    }

    /// What the big figure above the subscriptions adds up.
    enum Spending {
        /// Still to come this month.
        case remaining
        /// This month, with nothing left to come.
        case allPaid
        case planned, spent
    }

    /// 本月待扣 · 4 笔 / Due in January · 6 charges.
    static func spending(_ kind: Spending, count n: Int, month: YMD, isThisMonth: Bool, _ lang: AppLanguage) -> String {
        let name = monthName(month, lang)
        switch lang {
        case .zh:
            if n == 0 { return isThisMonth ? "本月没有扣费" : "\(name)没有扣费" }
            switch kind {
            case .remaining: return "本月待扣 · \(n) 笔"
            case .allPaid: return "本月已扣完 · \(n) 笔"
            case .planned: return "\(name)预计支出 · \(n) 笔"
            case .spent: return "\(name)已支出 · \(n) 笔"
            }
        case .en:
            if n == 0 { return isThisMonth ? "Nothing due this month" : "Nothing \(kind == .spent ? "paid" : "due") in \(name)" }
            let charges = n == 1 ? "1 charge" : "\(n) charges"
            switch kind {
            case .remaining: return "Remaining this month · \(charges)"
            case .allPaid: return "All paid this month · \(charges)"
            case .planned: return "Due in \(name) · \(charges)"
            case .spent: return "Paid in \(name) · \(charges)"
            }
        case .ja:
            if n == 0 { return isThisMonth ? "今月の支払いはありません" : "\(name)の支払いはありません" }
            switch kind {
            case .remaining: return "今月の残り · \(n)件"
            case .allPaid: return "今月は支払い済み · \(n)件"
            case .planned: return "\(name)の支払い予定 · \(n)件"
            case .spent: return "\(name)の支払い · \(n)件"
            }
        }
    }

    /// 每月 / Every 2 weeks / 3か月ごと.
    static func cycle(_ cycle: BillingCycle, _ lang: AppLanguage) -> String {
        let n = cycle.count
        switch (lang, cycle.unit) {
        case (.zh, .week): return n == 1 ? "每周" : "每 \(n) 周"
        case (.zh, .month): return n == 1 ? "每月" : (n == 3 ? "每季" : (n == 6 ? "每半年" : "每 \(n) 个月"))
        case (.zh, .year): return n == 1 ? "每年" : "每 \(n) 年"
        case (.en, .week): return n == 1 ? "Weekly" : "Every \(n) weeks"
        case (.en, .month): return n == 1 ? "Monthly" : (n == 3 ? "Quarterly" : "Every \(n) months")
        case (.en, .year): return n == 1 ? "Yearly" : "Every \(n) years"
        case (.ja, .week): return n == 1 ? "毎週" : "\(n)週間ごと"
        case (.ja, .month): return n == 1 ? "毎月" : (n == 6 ? "半年ごと" : "\(n)か月ごと")
        case (.ja, .year): return n == 1 ? "毎年" : "\(n)年ごと"
        }
    }

    /// 不提醒 / On the day / 3日前.
    static func reminder(_ daysBefore: Int?, _ lang: AppLanguage) -> String {
        guard let n = daysBefore else { return L10n.t("remind_never", lang) }
        switch lang {
        case .zh: return n == 0 ? "当天提醒" : "提前 \(n) 天提醒"
        case .en: return n == 0 ? "On the day" : (n == 1 ? "1 day before" : "\(n) days before")
        case .ja: return n == 0 ? "当日に通知" : "\(n)日前に通知"
        }
    }

    /// 距元旦还有 39 天 / 39 days until New Year's Day
    static func countdown(_ name: String, days: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .zh: return days == 1 ? "明天就是\(name)" : "距\(name)还有 \(days) 天"
        case .en: return days == 1 ? "\(name) is tomorrow" : "\(days) days until \(name)"
        case .ja: return days == 1 ? "明日は\(name)" : "\(name)まであと\(days)日"
        }
    }
}

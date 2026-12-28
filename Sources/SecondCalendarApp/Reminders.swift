import Foundation
@preconcurrency import UserNotifications
import CalendarCore

/// Notifications for the next 60 days, rebuilt whenever settings, holidays or subscriptions change:
/// - at 20:00 the evening before a make-up workday or the first day of a holiday, on the main calendar;
/// - at 10:00, as many days before a subscription is charged as was chosen for it.
@MainActor
enum Reminders {
    static let prefix = "sc-"
    private static let days = 60
    /// macOS keeps no more than 64 waiting per app; the ones furthest away can wait for the next rebuild.
    private static let limit = 60
    /// Only the latest call goes through.
    private static var generation = 0

    private struct Item {
        let id: String
        let fire: Date
        let title: String
        let body: String
    }

    /// UNUserNotificationCenter needs a real app bundle (not `swift run`).
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    static func reschedule() {
        guard available else { return }
        generation += 1
        let mine = generation
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            guard mine == generation else { return }
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
            let items = (holidays() + charges()).filter { $0.fire > Date() }.sorted { $0.fire < $1.fire }.prefix(limit)
            // Ask for permission only once there is something to say.
            guard !items.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true,
                  mine == generation else { return }
            for item in items {
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.body
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fire)
                try? await center.add(UNNotificationRequest(identifier: prefix + item.id, content: content,
                                                            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                guard mine == generation else { return }
            }
        }
    }

    private static func holidays() -> [Item] {
        let settings = AppSettings.shared
        guard settings.holidayReminders else { return [] }
        let region = settings.primaryRegion
        let lang = settings.language
        let store = HolidayStore.shared
        let today = YMD(date: Date())
        return (1...days).compactMap { i in
            let day = today.adding(days: i)
            let marks = store.marks(on: day, region: region)
            let title: String, body: String
            if let work = marks.first(where: { $0.kind == .workday }), day.isWeekend {
                title = L10n.t("reminder_workday_title", lang)
                body = String(format: L10n.t("reminder_workday_body", lang), work.name(lang))
            } else if let off = marks.first(where: { $0.kind == .off }), !store.isOffDay(day.adding(days: -1), region: region) {
                title = L10n.t("reminder_holiday_title", lang)
                body = off.name(lang)
            } else {
                return nil
            }
            return Item(id: "\(day)", fire: day.adding(days: -1).start().addingTimeInterval(20 * 3600), title: title, body: body)
        }
    }

    private static func charges() -> [Item] {
        let settings = AppSettings.shared
        let lang = settings.language
        let today = YMD(date: Date())
        return Ledger.reminders(SubscriptionsModel.shared.all, from: today, through: today.adding(days: days)).map { reminder in
            let s = reminder.bill.subscription
            let title: String
            switch reminder.daysBefore {
            case 0: title = String(format: L10n.t("reminder_bill_today", lang), s.name)
            case 1: title = String(format: L10n.t("reminder_bill_tomorrow", lang), s.name)
            default: title = String(format: L10n.t("reminder_bill_later", lang), s.name, reminder.daysBefore)
            }
            return Item(id: "bill-\(reminder.bill.id)", fire: reminder.day.start().addingTimeInterval(10 * 3600), title: title,
                        body: "\(Money.text(s.amount, s.currency, main: settings.currency)) · \(Fmt.shortDate(reminder.bill.day, lang))")
        }
    }
}

/// Checks for newer holiday files every few days.
@MainActor
enum HolidayRefresh {
    static func runIfDue() async {
        let last = UserDefaults.standard.object(forKey: "holidayRefreshedAt") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 3 * 24 * 3600 else { return }
        let year = YMD(date: Date()).year
        await HolidayUpdater.refresh(years: [year, year + 1])
        UserDefaults.standard.set(Date(), forKey: "holidayRefreshedAt")
        AppSettings.shared.holidayRevision += 1
        Reminders.reschedule()
    }
}

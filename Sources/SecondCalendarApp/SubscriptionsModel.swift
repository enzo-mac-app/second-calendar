import Foundation
import CalendarCore

/// A subscription while it is being filled in.
struct SubscriptionDraft: Equatable, Identifiable {
    /// A new one each time the form opens.
    let id = UUID()
    /// The one being changed; nil when adding.
    var original: Subscription?
    /// Still picking what it is.
    var isPicking: Bool
    var search = ""

    var serviceID: String?
    var name = ""
    /// As typed; only something that isn't a built-in service has one.
    var website = ""
    var colorIndex = 0
    var amountText = ""
    var currency: String
    var cycle = BillingCycle.monthly
    var firstCharge: YMD
    var remindDaysBefore: Int?

    init(on day: YMD, currency: String, remindDaysBefore: Int?) {
        isPicking = true
        firstCharge = day
        self.currency = currency
        self.remindDaysBefore = remindDaysBefore
    }

    init(editing s: Subscription) {
        original = s
        isPicking = false
        serviceID = s.serviceID
        name = s.name
        website = s.website ?? ""
        colorIndex = s.colorIndex
        amountText = Money.editable(s.amount, s.currency)
        currency = s.currency
        cycle = s.cycle
        firstCharge = s.firstCharge
        remindDaysBefore = s.remindDaysBefore
    }

    /// The website to get the icon from. Nil while it isn't a whole address.
    var site: Website? { serviceID == nil ? Website(website) : nil }

    enum Missing { case name, amount }

    /// What has to be filled in before it can be saved.
    var missing: Missing? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .name }
        return Money.parse(amountText) == nil ? .amount : nil
    }

    /// Nil until there is a name and a price.
    var subscription: Subscription? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let amount = Money.parse(amountText) else { return nil }
        return Subscription(id: original?.id ?? UUID(), name: name, serviceID: serviceID, website: site?.text, colorIndex: colorIndex,
                            amount: amount, currency: currency, cycle: cycle, firstCharge: firstCharge, remindDaysBefore: remindDaysBefore,
                            stoppedOn: original?.stoppedOn)
    }
}

/// The subscriptions, kept in one readable file, and the exchange rates for adding them up.
@MainActor
final class SubscriptionsModel: ObservableObject {
    static let shared = SubscriptionsModel(folder: AppConfig.dataFolder)

    @Published private(set) var all: [Subscription] = []
    @Published private(set) var rates = ExchangeRates.bundled
    /// What went wrong with the file, to show above the list.
    @Published private(set) var problem: String?
    /// The form being filled in. Kept here so that it is still there if the drop-down closes meanwhile.
    @Published var draft: SubscriptionDraft?

    /// Nil: only in memory (samples for screenshots).
    private let folder: URL?
    var file: URL? { folder?.appendingPathComponent("subscriptions.json") }
    private var ratesFile: URL? { folder?.appendingPathComponent("rates.json") }
    private var isFetchingRates = false

    init(folder: URL?) {
        self.folder = folder
        load()
    }

    init(samples: [Subscription]) {
        folder = nil
        all = samples
    }

    private func load() {
        if let ratesFile, let data = try? Data(contentsOf: ratesFile),
           let saved = try? JSONDecoder().decode(ExchangeRates.self, from: data), saved.date >= rates.date {
            rates = saved
        }
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            all = try SubscriptionFile.decode(Data(contentsOf: file)).subscriptions
        } catch {
            // Never write over a file that can't be read: put it aside first.
            let kept = "subscriptions-\(YMD(date: Date()))-\(Int(Date().timeIntervalSince1970) % 100_000).json"
            try? FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(kept))
            problem = String(format: AppSettings.shared.t("subs_not_read"), kept)
        }
    }

    private func save() {
        defer { Reminders.reschedule() }
        guard let folder, let file else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try SubscriptionFile(subscriptions: all).encoded().write(to: file, options: .atomic)
            if self === Self.shared { SiteIcons.shared.tidy(keeping: all.compactMap(\.site)) }
            problem = nil
        } catch {
            problem = String(format: AppSettings.shared.t("subs_not_saved"), error.localizedDescription)
        }
    }

    /// Adds it, or replaces the one with the same id.
    func put(_ subscription: Subscription) {
        if let i = all.firstIndex(where: { $0.id == subscription.id }) {
            all[i] = subscription
        } else {
            all.append(subscription)
        }
        save()
        loadIcons()
        Task { await refreshRates() }
    }

    func delete(_ id: UUID) {
        all.removeAll { $0.id == id }
        save()
    }

    /// Gets the website icons that aren't here yet.
    func loadIcons() {
        guard folder != nil else { return }
        all.compactMap(\.site).forEach { SiteIcons.shared.load($0) }
    }

    /// Downloads today's rates if there is anything to convert and they haven't been fetched today.
    /// Returns false if that was tried and failed.
    @discardableResult
    func refreshRates(force: Bool = false) async -> Bool {
        let main = AppSettings.shared.currency
        guard let ratesFile, !isFetchingRates else { return true }
        let today = YMD(date: Date()).description
        let key = "ratesFetchedOn"
        guard force || (all.contains { $0.currency != main } && UserDefaults.standard.string(forKey: key) != today) else { return true }
        isFetchingRates = true
        defer { isFetchingRates = false }
        guard let fresh = await ExchangeRates.download() else { return false }
        rates = fresh
        UserDefaults.standard.set(today, forKey: key)
        try? FileManager.default.createDirectory(at: ratesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(fresh).write(to: ratesFile, options: .atomic)
        return true
    }

    // MARK: Editing

    func startAdding(on day: YMD) {
        let settings = AppSettings.shared
        draft = SubscriptionDraft(on: day, currency: settings.currency, remindDaysBefore: settings.defaultReminder)
    }

    func startEditing(_ subscription: Subscription) {
        draft = SubscriptionDraft(editing: subscription)
    }
}

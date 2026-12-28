import SwiftUI
import CalendarCore

/// Adding and changing a subscription, in place of the calendar: first what it is, then what it costs and when.
struct SubscriptionEditor: View {
    @ObservedObject var model: SubscriptionsModel
    /// What to go on showing while the form slides away after saving.
    let initial: SubscriptionDraft
    let today: YMD
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var icons = SiteIcons.shared
    @State private var confirmsDelete = false
    /// Save was pressed with something missing.
    @State private var asksForRest = false
    /// Return was pressed on something that isn't a website yet.
    @State private var isAddressOdd = false
    @FocusState private var focus: Field?

    private enum Field { case search, amount, name, website }

    private var lang: AppLanguage { settings.language }
    private func t(_ key: String) -> String { settings.t(key) }

    /// Not once it slides away, whether or not the next form is there already.
    private var isOpen: Bool { model.draft?.id == initial.id }

    private var draft: Binding<SubscriptionDraft> {
        Binding(get: { isOpen ? model.draft ?? initial : initial }, set: { if isOpen { model.draft = $0 } })
    }

    var body: some View {
        let isPicking = draft.wrappedValue.isPicking
        VStack(spacing: 0) {
            bar.frame(height: PopoverLayout.topBar)
            ZStack(alignment: .top) {
                if isPicking {
                    picker.transition(.move(edge: .leading).combined(with: .opacity))
                } else {
                    form.transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .clipped()
        .animation(.snappy(duration: 0.25), value: isPicking)
        .onAppear { focusFirstField() }
        .onExitCommand(perform: goBack)
    }

    private func focusFirstField() {
        let d = draft.wrappedValue
        // Once the slide is under way; a field that is still off screen can't take the focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if d.isPicking { focus = .search } else if d.original == nil { focus = d.name.isEmpty ? .name : .amount }
        }
    }

    // MARK: Bar

    private var bar: some View {
        ZStack {
            HStack {
                RoundButton(systemName: "chevron.left", help: t("back"), action: goBack)
                Spacer()
                if !draft.wrappedValue.isPicking {
                    SolidButton(title: t("save"), action: save)
                        .keyboardShortcut(.defaultAction)
                }
            }
            Text(t(draft.wrappedValue.original == nil ? "add_subscription" : "edit_subscription"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, PopoverLayout.margin - 2)
    }

    private func goBack() {
        if draft.wrappedValue.original == nil && !draft.wrappedValue.isPicking {
            draft.wrappedValue.isPicking = true
            focusFirstField()
        } else {
            close {}
        }
    }

    /// Always there to press: with something missing it says what, and puts the cursor there.
    private func save() {
        guard isOpen else { return }
        if let subscription = draft.wrappedValue.subscription {
            close { model.put(subscription) }
        } else {
            asksForRest = true
            focus = draft.wrappedValue.missing == .name ? .name : .amount
        }
    }

    /// Does it once: a second click can still land on the form while it slides away, showing what it started with.
    private func close(_ change: () -> Void) {
        guard isOpen else { return }
        change()
        model.draft = nil
    }

    // MARK: What it is

    private var picker: some View {
        let query = draft.wrappedValue.search.trimmingCharacters(in: .whitespacesAndNewlines)
        // "netflix.com" is Netflix; other addresses are something of one's own, with the icon from there.
        let site = Website(query)
        let found = site.map { ServiceCatalog.named($0.name).map { [$0] } ?? [] } ?? ServiceCatalog.search(query, region: settings.primaryRegion)
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.inkSoft)
                TextField(t("search_service"), text: draft.search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focus, equals: .search)
                    .onSubmit { if let first = found.first { choose(first) } else if !query.isEmpty { choose(custom: query) } }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Theme.chip))
            .padding(.horizontal, PopoverLayout.margin)
            .padding(.bottom, 10)

            ScrollView(.vertical) {
                VStack(spacing: 14) {
                    if !query.isEmpty, ServiceCatalog.named(query) == nil {
                        ListRow(title: String(format: t("add_custom"), site?.text ?? query), subtitle: t(site == nil ? "custom_subscription" : "custom_website"),
                                action: { choose(custom: query) }) {
                            ServiceTile(name: site?.name ?? query, colorIndex: Self.color(for: site?.name ?? query))
                        } trailing: {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 14) {
                        ForEach(found) { service in ServiceButton(service: service, name: service.name(lang)) { choose(service) } }
                    }
                }
                .padding(.horizontal, PopoverLayout.margin + 2)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.never)
        }
    }

    private func choose(_ service: Service) {
        var d = draft.wrappedValue
        d.serviceID = service.id
        d.name = service.name(lang)
        d.website = ""
        d.isPicking = false
        draft.wrappedValue = d
        focusFirstField()
    }

    /// A name, or a website to get the name and the icon from.
    private func choose(custom query: String) {
        let site = Website(query)
        let name = site?.name ?? query
        if let site { icons.load(site, again: true) }
        var d = draft.wrappedValue
        d.serviceID = nil
        d.name = name
        d.website = site?.text ?? ""
        d.colorIndex = Self.color(for: name)
        d.isPicking = false
        draft.wrappedValue = d
        focusFirstField()
    }

    /// The same name always starts with the same colour.
    private static func color(for name: String) -> Int {
        name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 } % Theme.palette.count
    }

    // MARK: What it costs and when

    private var form: some View {
        let d = draft.wrappedValue
        let missing = asksForRest ? d.missing : nil
        return VStack(spacing: 0) {
            tile
                .padding(.top, 10)
            amount
                .padding(.top, 10)
            Text(missing.map { t($0 == .name ? "name_missing" : "price_missing") } ?? conversion ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(missing == nil ? Theme.inkSoft : Theme.holiday)
                .padding(.top, 1)

            VStack(spacing: 0) {
                row(t("name")) {
                    TextField(t("name"), text: draft.name)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .font(.system(size: 13, weight: .medium))
                        .focused($focus, equals: .name)
                        .onSubmit { if draft.wrappedValue.amountText.isEmpty { focus = .amount } else { save() } }
                }
                line
                if d.serviceID == nil {
                    row(t("site_address")) {
                        TextField(t("website_prompt"), text: draft.website)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .font(.system(size: 13, weight: .medium))
                            .focused($focus, equals: .website)
                            // Return gets the icon and leaves the form open, to see it.
                            .onSubmit { if let site = draft.wrappedValue.site { icons.load(site, again: true) } else { isAddressOdd = true } }
                            .onChange(of: d.website) { isAddressOdd = false }
                    }
                    line
                }
                row(t("cycle")) { cyclePicker }
                line
                row(t("charge_date")) {
                    DatePicker("", selection: date, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                        .environment(\.locale, lang.locale)
                        .environment(\.calendar, Calendar(identifier: .gregorian))
                }
                line
                row(t("reminder")) { reminderPicker }
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.paper))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.paperEdge.opacity(0.7), lineWidth: 0.75))
            .padding(.top, 16)

            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Theme.inkSoft)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.top, 9)
            Spacer(minLength: 12)
            if let original = d.original { ending(original) }
        }
        .padding(.horizontal, PopoverLayout.margin)
        .padding(.bottom, 14)
        .animation(.snappy(duration: 0.3), value: d.site.map(icons.state))
        .task(id: d.site) {
            // Once the typing stops.
            guard let site = d.site, (try? await Task.sleep(for: .seconds(0.7))) != nil else { return }
            icons.load(site)
        }
    }

    /// How the website is doing, or else how the charge date works.
    private var hint: String {
        let d = draft.wrappedValue
        if let site = d.site {
            switch icons.state(site) {
            case .loading: return String(format: t("icon_loading"), site.host)
            case .failed: return String(format: t("icon_failed"), site.host)
            case .unknown, .ready: break
            }
        } else if d.serviceID == nil, isAddressOdd || focus != .website, !d.website.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return t("website_odd")
        }
        return t("charge_date_hint")
    }

    /// The icon; letter tiles change colour when clicked.
    @ViewBuilder
    private var tile: some View {
        let d = draft.wrappedValue
        let state = d.site.map(icons.state)
        if d.serviceID != nil || state == .ready {
            SubscriptionTile(d, size: 54)
                .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else {
            Button { draft.wrappedValue.colorIndex = (d.colorIndex + 1) % Theme.palette.count } label: {
                SubscriptionTile(d, size: 54)
                    .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
                    .overlay(alignment: .bottomTrailing) {
                        badge(isLoading: state == .loading)
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(Theme.sticker).shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5))
                            .offset(x: 6, y: 5)
                    }
            }
            .buttonStyle(.plain)
            .help(t("change_colour"))
            .accessibilityLabel(t("change_colour"))
        }
    }

    @ViewBuilder
    private func badge(isLoading: Bool) -> some View {
        if isLoading {
            ProgressView().controlSize(.mini).scaleEffect(0.8)
        } else {
            Image(systemName: "paintpalette.fill").font(.system(size: 9)).foregroundStyle(Theme.inkSoft)
        }
    }

    private var amount: some View {
        let d = draft.wrappedValue
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Menu {
                Picker("", selection: draft.currency) {
                    ForEach(Currency.all) { Text("\($0.code)  \($0.name(lang))").tag($0.code) }
                }
                .labelsHidden()
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 2) {
                    Text(Money.symbol(d.currency, main: settings.currency).trimmingCharacters(in: .whitespaces))
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.inkSoft)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            // A menu doesn't pass on where the text in it stands.
            .alignmentGuide(.firstTextBaseline) { _ in NSFont.systemFont(ofSize: 26, weight: .semibold).ascender }
            .help(t("currency"))
            .accessibilityLabel("\(t("currency")): \(d.currency)")

            // The field is as wide as what's in it, so sign and number stay centred together. The 0 is drawn here
            // because a field this large puts its own placeholder too far to the left while it has the focus.
            Text(d.amountText.isEmpty ? "0" : d.amountText)
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(d.amountText.isEmpty ? Theme.inkFaint : .clear)
                .lineLimit(1)
                .accessibilityHidden(true)
                .padding(.trailing, 6)
                .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                    TextField("", text: draft.amountText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .focused($focus, equals: .amount)
                        .onSubmit(save)
                        .accessibilityLabel(t("price"))
                }
        }
        .frame(maxWidth: PopoverLayout.width - 60)
    }

    /// "≈ ¥86.80" under a price in another currency.
    private var conversion: String? {
        let d = draft.wrappedValue
        guard d.currency != settings.currency, let amount = Money.parse(d.amountText), amount > 0,
              let converted = model.rates.convert(amount, from: d.currency, to: settings.currency) else { return nil }
        return "≈ " + Money.text(converted, settings.currency, main: settings.currency)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.inkSoft).fixedSize()
            Spacer(minLength: 0)
            content()
        }
        .frame(height: 42)
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(height: 0.5) }

    private var cyclePicker: some View {
        pillMenu(Fmt.cycle(draft.wrappedValue.cycle, lang)) {
            Picker("", selection: draft.cycle) {
                ForEach(BillingCycle.presets, id: \.self) { Text(Fmt.cycle($0, lang)).tag($0) }
                // One set by hand in the file.
                if !BillingCycle.presets.contains(draft.wrappedValue.cycle) {
                    Text(Fmt.cycle(draft.wrappedValue.cycle, lang)).tag(draft.wrappedValue.cycle)
                }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        }
    }

    private var reminderPicker: some View {
        pillMenu(Fmt.reminder(draft.wrappedValue.remindDaysBefore, lang)) {
            Picker("", selection: draft.remindDaysBefore) {
                Text(t("remind_never")).tag(Int?.none)
                ForEach([0, 1, 2, 3, 7], id: \.self) { Text(Fmt.reminder($0, lang)).tag(Int?.some($0)) }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        }
    }

    private func pillMenu<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkSoft)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var date: Binding<Date> {
        Binding(get: { draft.wrappedValue.firstCharge.noon() }, set: { draft.wrappedValue.firstCharge = YMD(date: $0) })
    }

    // MARK: Stopping and deleting

    private func ending(_ original: Subscription) -> some View {
        VStack(spacing: 8) {
            Text(confirmsDelete ? t("delete_confirm") : t(original.isStopped ? "resume_hint" : "stop_hint"))
                .font(.system(size: 11))
                .foregroundStyle(confirmsDelete ? Theme.holiday : Theme.inkSoft)
            HStack(spacing: 8) {
                if confirmsDelete {
                    wideButton(t("cancel"), color: Theme.ink) { confirmsDelete = false }
                    wideButton(t("delete_now"), color: Theme.holiday) { close { model.delete(original.id) } }
                } else {
                    wideButton(t(original.isStopped ? "resume_subscription" : "stop_subscription"), color: Theme.ink) {
                        // Along with whatever else was changed, if that can be saved.
                        var changed = draft.wrappedValue.subscription ?? original
                        changed.stoppedOn = original.isStopped ? nil : today
                        close { model.put(changed) }
                    }
                    wideButton(t("delete"), color: Theme.holiday) { confirmsDelete = true }
                }
            }
        }
    }

    private func wideButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(Capsule().fill(Theme.chip))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// One service to pick from.
private struct ServiceButton: View {
    let service: Service
    let name: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ServiceTile(service, size: 46)
                    .shadow(color: .black.opacity(hover ? 0.2 : 0.1), radius: hover ? 5 : 2.5, y: hover ? 3 : 1.5)
                    .scaleEffect(hover ? 1.06 : 1)
                Text(name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.snappy(duration: 0.18), value: hover)
        .help(name)
    }
}

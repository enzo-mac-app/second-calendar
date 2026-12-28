import SwiftUI
import CalendarCore

/// Everything printed on one page, worked out beforehand: the page on screen and the picture of it that
/// gets turned over (PageFlip) are drawn from the same values.
struct PageContent {
    enum Face {
        /// Lunar date, holidays and event dots.
        case day(DayInfo)
        /// What is charged that day; `paid` once the day has passed.
        case bills([Bill], paid: Bool)
    }

    struct Cell: Identifiable {
        let day: YMD
        let inMonth: Bool
        let isToday: Bool
        let isSelected: Bool
        let face: Face
        var id: YMD { day }
    }

    let month: YMD
    let title: String
    let year: String
    /// 丙午马年, next to the year on the Chinese calendar.
    let note: String?
    let weekdays: [String]
    /// Whole weeks: 28, 35 or 42 days.
    let cells: [Cell]
    /// The "Today" chip, when the page isn't the current month; nil hides it.
    let todayTitle: String?
}

struct CalendarPage: View {
    struct Actions {
        let turn: (Int) -> Void
        let today: () -> Void
        let pick: (PageContent.Cell) -> Void
        /// The tooltip of a day, e.g. what is charged.
        let hint: (PageContent.Cell) -> String
        /// What VoiceOver says about a day.
        let label: (PageContent.Cell) -> String
        let previous, next: String
    }

    static let size = CGSize(width: 316, height: 294)
    static let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    /// Every page has the same height, so months with fewer weeks get taller rows.
    private static let gridHeight: CGFloat = 215

    let content: PageContent
    /// Nil on the picture that is turned over.
    var actions: Actions?

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 18)
            HStack(spacing: 0) {
                ForEach(Array(content.weekdays.enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.inkSoft.opacity(0.85))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 25)
            .padding(.horizontal, 13)
            grid
            Spacer(minLength: 0)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(Self.shape.fill(Theme.paper))
        .overlay(Self.shape.strokeBorder(Theme.paperEdge.opacity(0.7), lineWidth: 0.75))
    }

    private var header: some View {
        HStack(spacing: 5) {
            // On its own, so the title stays put whether or not the chip is there.
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(content.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
                Text(content.year)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.inkSoft.opacity(0.75))
                    .fixedSize()
                if let note = content.note {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.inkSoft)
                        .padding(.leading, 2)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if let title = content.todayTitle {
                    Button { actions?.today() } label: {
                        Text(title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 21)
                            .background(Capsule().fill(Theme.chip))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                ChevronButton(systemName: "chevron.left", help: actions?.previous ?? "") { actions?.turn(-1) }
                ChevronButton(systemName: "chevron.right", help: actions?.next ?? "") { actions?.turn(1) }
            }
            .fixedSize()
        }
        .frame(height: 28)
        .padding(.leading, 19)
        .padding(.trailing, 11)
    }

    private var grid: some View {
        let weeks = content.cells.count / 7
        return VStack(spacing: 0) {
            ForEach(0..<weeks, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(content.cells[(week * 7)..<(week * 7 + 7)]) { cell in
                        DayCell(cell: cell, live: actions != nil)
                            .onTapGesture { actions?.pick(cell) }
                            .help(actions?.hint(cell) ?? "")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(actions?.label(cell) ?? "")
                            .accessibilityAddTraits(cell.isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { actions?.pick(cell) }
                    }
                }
                .frame(height: Self.gridHeight / CGFloat(weeks))
            }
        }
        .padding(.horizontal, 13)
    }
}

private struct ChevronButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hover ? Theme.ink : Theme.inkSoft)
                .frame(width: 27, height: 27)
                .background(Circle().fill(hover ? Theme.chip : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct DayCell: View {
    let cell: PageContent.Cell
    /// False on the picture that is turned over: nothing there reacts.
    let live: Bool
    @State private var hover = false

    var body: some View {
        ZStack {
            switch cell.face {
            case .day(let info): dayFace(info)
            case .bills(let bills, let paid):
                if bills.isEmpty { emptyFace } else { billsFace(bills, paid: paid) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hover = live && $0 }
    }

    private func number(_ color: Color) -> some View {
        Text("\(cell.day.day)")
            .font(.system(size: 13.5, weight: cell.isToday ? .semibold : .medium).monospacedDigit())
            .foregroundStyle(color)
    }

    private var highlight: Color {
        if cell.isToday { return Theme.solid }
        if cell.isSelected { return Theme.chip }
        return hover ? Theme.chip.opacity(0.6) : .clear
    }

    // MARK: Calendar

    @ViewBuilder
    private func dayFace(_ info: DayInfo) -> some View {
        let color: Color = cell.isToday ? Theme.onSolid : (info.isOff ? Theme.holiday : Theme.ink)
        if info.isLunar {
            // Lunar labels are short, so the circle holds the number and the label.
            VStack(spacing: -1) {
                number(color)
                label(info, color: cell.isToday ? Theme.onSolid.opacity(0.8) : (info.subtitleIsSpecial ? Theme.holiday : Theme.inkSoft))
                    .frame(width: 33)
                dots(info.dots).padding(.top, 1.5)
            }
            .offset(y: 0.5)
            .background(Circle().fill(highlight).frame(width: 35.5, height: 35.5))
            .overlay(alignment: .topTrailing) { badge(info).offset(x: 6, y: -2) }
            .opacity(cell.inMonth ? 1 : 0.36)
        } else {
            // Holiday names can be long ("Black Friday"): the circle holds the number, the name goes below.
            VStack(spacing: 0) {
                number(color)
                    .frame(width: 24, height: 23)
                    .background(Circle().fill(highlight).frame(width: 25, height: 25))
                    .overlay(alignment: .topTrailing) { badge(info).offset(x: 3, y: 0) }
                VStack(spacing: 0.5) {
                    if !info.subtitle.isEmpty {
                        label(info, color: info.subtitleIsSpecial ? Theme.holiday : Theme.inkSoft).padding(.horizontal, 2.5)
                    }
                    dots(info.dots).padding(.top, info.subtitle.isEmpty ? 2 : 0)
                }
                .frame(height: 13, alignment: .top)
            }
            .offset(y: 1.5)
            .opacity(cell.inMonth ? 1 : 0.36)
        }
    }

    private func label(_ info: DayInfo, color: Color) -> some View {
        Text(info.subtitle.isEmpty ? " " : info.subtitle)
            .font(.system(size: 8.5, weight: info.subtitleIsSpecial ? .semibold : .regular))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .allowsTightening(true)
            .frame(height: 11)
    }

    private func dots(_ colors: [Color]) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                Circle().fill(color).frame(width: 3.5, height: 3.5)
            }
        }
        .frame(height: 3.5)
    }

    /// 休 / 班 / 祝 as a little sticker; in English, where words don't fit, a dot.
    @ViewBuilder
    private func badge(_ info: DayInfo) -> some View {
        if let badge = info.badge, badge.text.isEmpty {
            Circle().fill(badge.color).frame(width: 4.5, height: 4.5)
        } else if let badge = info.badge {
            Text(badge.text)
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(badge.color)
                .frame(width: 12, height: 12)
                .background(Circle().fill(Theme.sticker).shadow(color: .black.opacity(0.18), radius: 1, y: 0.5))
        }
    }

    // MARK: Subscriptions

    private var emptyFace: some View {
        ZStack {
            Circle().fill(highlight).frame(width: 27, height: 27)
            if hover && !cell.isToday {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.inkSoft)
            } else {
                number(cell.isToday ? Theme.onSolid : (cell.inMonth ? Theme.ink : Theme.inkFaint))
            }
        }
    }

    private func billsFace(_ bills: [Bill], paid: Bool) -> some View {
        ZStack {
            if bills.count == 1 {
                sticker(bills[0], size: 28).offset(x: -1.5, y: -1.5)
            } else {
                // Two or more on one day: fanned out, the first in front.
                sticker(bills[1], size: 24).offset(x: 5, y: -4)
                sticker(bills[0], size: 24).offset(x: -5.5, y: 0)
            }
        }
        .scaleEffect(hover ? 1.08 : 1)
        .animation(.snappy(duration: 0.18), value: hover)
        .overlay(alignment: .topTrailing) {
            if bills.count > 2 {
                Text("\(bills.count)")
                    .font(.system(size: 8, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.onSolid)
                    .frame(minWidth: 12, minHeight: 12)
                    .background(Capsule().fill(Theme.solid))
                    .offset(x: 5, y: -5)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 1.5) {
                if paid {
                    Image(systemName: "checkmark").font(.system(size: 6, weight: .bold)).foregroundStyle(Theme.working)
                }
                Text("\(cell.day.day)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(cell.isToday ? Theme.onSolid : Theme.ink)
            }
            .padding(.horizontal, 3.5)
            .frame(minWidth: 13.5, minHeight: 13.5)
            .background(Capsule().fill(cell.isToday ? Theme.solid : Theme.sticker).shadow(color: .black.opacity(0.16), radius: 1.2, y: 0.6))
            .fixedSize()
            .offset(x: paid ? 7 : 4, y: 3)
        }
        .background {
            if cell.isSelected { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.chip).frame(width: 40, height: 40) }
        }
    }

    private func sticker(_ bill: Bill, size: CGFloat) -> some View {
        // Stuck on by hand: each one keeps its own slight tilt.
        let tilts: [Double] = [5, -6, 7, -4]
        return SubscriptionTile(bill.subscription, size: size)
            .rotationEffect(.degrees(tilts[Int(bill.subscription.id.uuid.15) % tilts.count]))
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1.5)
    }
}

/// The wire along the top.
struct SpiralRings: View {
    static let count = 12
    /// How far the wire stands above the page.
    static let above: CGFloat = 7

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.count, id: \.self) { i in
                if i > 0 { Spacer(minLength: 0) }
                ring
            }
        }
        .padding(.horizontal, 27.5)
        .frame(width: CalendarPage.size.width, height: 19.5, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var ring: some View {
        ZStack(alignment: .top) {
            // The hole the wire goes through.
            Circle()
                .fill(LinearGradient(colors: [Theme.dynamic(0x4E4E4D, 0x050505), Theme.dynamic(0x8C8C8A, 0x161618)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 8.8, height: 8.8)
                .offset(y: 10.6)
            Capsule()
                .fill(LinearGradient(stops: [
                    .init(color: Theme.dynamic(0x9C9C9A, 0x6E6E72), location: 0),
                    .init(color: Theme.dynamic(0xFAFAF9, 0xE6E6E8), location: 0.34),
                    .init(color: Theme.dynamic(0xD2D2D0, 0xACACAF), location: 0.58),
                    .init(color: Theme.dynamic(0x757573, 0x4C4C50), location: 1),
                ], startPoint: .leading, endPoint: .trailing))
                .frame(width: 6, height: 17.4)
                .shadow(color: .black.opacity(0.25), radius: 1, x: 0.8, y: 0.5)
        }
        .frame(width: 8.8, height: 19.5, alignment: .top)
    }
}

/// The pages underneath, showing at the bottom edge.
struct PageStack: View {
    /// How far they stick out below the top page.
    static let depth: CGFloat = 8

    var body: some View {
        ZStack(alignment: .top) {
            layer(inset: 8, drop: Self.depth, tone: 0.6)
            layer(inset: 5, drop: Self.depth * 0.66, tone: 0.75)
            layer(inset: 2, drop: Self.depth * 0.33, tone: 0.9)
        }
        .frame(width: CalendarPage.size.width, height: CalendarPage.size.height + Self.depth, alignment: .top)
        .compositingGroup()
        .shadow(color: .black.opacity(0.09), radius: 12, y: 7)
        .accessibilityHidden(true)
    }

    private func layer(inset: CGFloat, drop: CGFloat, tone: Double) -> some View {
        CalendarPage.shape
            .fill(Theme.paperUnder)
            .overlay(CalendarPage.shape.strokeBorder(Theme.paperEdge.opacity(tone), lineWidth: 0.75))
            .frame(width: CalendarPage.size.width - inset * 2, height: CalendarPage.size.height)
            .offset(y: drop)
    }
}

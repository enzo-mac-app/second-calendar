import SwiftUI
import AppKit
import CalendarCore

/// Paper and ink: a white wall calendar on an off-white wall, with colour kept for what means something
/// (holidays, countries, service icons).
enum Theme {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }

    static let ink = dynamic(0x111111, 0xF4F4F2)
    /// Small text; kept dark enough to read at 9 points.
    static let inkSoft = dynamic(0x6E6E6B, 0xA3A3A0)
    /// Days of the months either side, the year.
    static let inkFaint = dynamic(0xBDBDBA, 0x5E5E62)
    static let hairline = dynamic(0xE6E6E3, 0x38383C)
    static let chip = dynamic(0xEFEFED, 0x323236)
    /// The drop-down's own opaque backing. The menu-bar window is a translucent material, so without
    /// this whatever sits behind it (a white web page, say) washes the grey text out.
    static let surface = dynamic(0xFAFAF9, 0x1C1C1E)
    static let paper = dynamic(0xFFFFFF, 0x2A2A2D)
    static let paperEdge = dynamic(0xE2E2DF, 0x404045)
    /// The pages under the top one.
    static let paperUnder = dynamic(0xF4F4F2, 0x232326)
    /// The chosen one of a few side by side.
    static let raised = dynamic(0xFFFFFF, 0x5A5A60)
    /// The small labels stuck on the page (dates on icons, 休 / 班).
    static let sticker = dynamic(0xFFFFFF, 0x3E3E43)
    /// Today, and the one thing to press.
    static let solid = dynamic(0x111111, 0xF4F4F2)
    static let onSolid = dynamic(0xFFFFFF, 0x111111)

    static let holiday = dynamic(0xD8463F, 0xFF7A70)
    static let workday = dynamic(0x6B6964, 0xA09E9A)
    static let working = dynamic(0x2F9E5B, 0x4CC27E)

    static func region(_ r: Region) -> Color {
        switch r {
        case .cn: return dynamic(0xE5484D, 0xFF6369)
        case .us: return dynamic(0x3E63DD, 0x7B9BFF)
        case .jp: return dynamic(0xC2298A, 0xF06AB5)
        }
    }

    /// Letter tiles for subscriptions without a built-in icon.
    static let palette: [UInt32] = [0x1F1F21, 0xE5484D, 0xF76B15, 0xEBA900, 0x2F9E5B, 0x0E8FE0, 0x6E56CF, 0xD6409F]
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

private struct IsSnapshotKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Rendering to a PNG: ImageRenderer can't draw AppKit-backed views (menus, scroll views), so
    /// those are swapped for plain ones.
    var isSnapshot: Bool {
        get { self[IsSnapshotKey.self] }
        set { self[IsSnapshotKey.self] = newValue }
    }
}

/// A small rounded tag.
struct Tag: View {
    let text: String
    var color: Color = Theme.inkSoft

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.12)))
    }
}

/// A round icon button: grey, or solid for the main action.
struct RoundButton: View {
    let systemName: String
    var solid = false
    var help = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) { RoundIcon(systemName: systemName, solid: solid) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }
}

struct RoundIcon: View {
    let systemName: String
    var solid = false
    @State private var hover = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: solid ? 13 : 12, weight: .semibold))
            .foregroundStyle(solid ? Theme.onSolid : Theme.ink)
            .frame(width: 28, height: 28)
            .background(Circle().fill(solid ? Theme.solid : Theme.chip))
            .opacity(hover ? 0.78 : 1)
            .contentShape(Circle())
            .onHover { hover = $0 }
    }
}

/// The black pill (Join, Save).
struct SolidButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .foregroundStyle(disabled ? Theme.inkSoft.opacity(0.7) : Theme.onSolid)
                .background(Capsule().fill(disabled ? Theme.chip : Theme.solid))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// Two or three words side by side, the chosen one on a white pill.
struct SegmentedPill<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var fontSize: CGFloat = 12.5
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let chosen = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.system(size: fontSize, weight: chosen ? .semibold : .medium))
                        .foregroundStyle(chosen ? Theme.ink : Theme.inkSoft)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if chosen {
                                Capsule().fill(Theme.raised)
                                    .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "chosen", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.chip))
    }
}

/// The row every list under the calendar uses: a tile, two lines of text, something on the right.
struct ListRow<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String
    var subtitleColor: Color = Theme.inkSoft
    var action: (() -> Void)?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            leading.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(subtitle)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(subtitleColor)
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            trailing
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hover && action != nil ? Theme.chip.opacity(0.7) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { action?() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(action == nil ? [] : .isButton)
        .accessibilityAction { action?() }
        .padding(.horizontal, -8)
    }
}

/// The 28-point rounded square at the start of a row, for things that aren't a service.
struct IconTile: View {
    let color: Color
    var systemName: String?
    var text: String?

    var body: some View {
        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .fill(color.opacity(0.14))
            .overlay {
                if let systemName {
                    Image(systemName: systemName).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                } else if let text {
                    Text(text).font(.system(size: 15))
                }
            }
    }
}

/// The list under the calendar. It scrolls once it is taller than `limits`, fading out at the bottom edge, and never
/// gets shorter while the drop-down is open, so the window doesn't jump about as you click through the days.
struct ListArea<Content: View>: View {
    var limits: ClosedRange<CGFloat>
    @ViewBuilder let content: Content
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var contentHeight: CGFloat = 0
    @State private var height: CGFloat = 0

    var body: some View {
        if isSnapshot {
            content.frame(maxWidth: .infinity, minHeight: limits.lowerBound, maxHeight: limits.upperBound, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .clipped()
        } else {
            let scrolls = contentHeight > limits.upperBound + 0.5
            ScrollView(.vertical) {
                content
                    .frame(maxWidth: .infinity, alignment: .top)
                    .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
            }
            .scrollIndicators(.never)
            .scrollDisabled(!scrolls)
            .frame(height: max(height, limits.lowerBound))
            .onPreferenceChange(HeightKey.self) { value in
                contentHeight = value
                height = max(height, min(value, limits.upperBound))
            }
            .onAppear { height = min(max(contentHeight, limits.lowerBound), limits.upperBound) }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(scrolls ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                }
                .padding(.horizontal, -12)
            }
        }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// "Upcoming", "Events": the heading of a list.
struct ListHeading: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
    }
}

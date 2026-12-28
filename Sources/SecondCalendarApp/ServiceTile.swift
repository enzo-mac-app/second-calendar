import SwiftUI
import CalendarCore

/// A subscription's icon: the service's mark, its website's icon, or its first letter.
struct SubscriptionTile: View {
    let serviceID: String?
    let site: Website?
    let name: String
    let colorIndex: Int
    var size: CGFloat = 28
    @ObservedObject private var icons = SiteIcons.shared

    init(_ s: Subscription, size: CGFloat = 28) {
        (serviceID, site, name, colorIndex, self.size) = (s.serviceID, s.site, s.name, s.colorIndex, size)
    }

    init(_ d: SubscriptionDraft, size: CGFloat = 28) {
        (serviceID, site, name, colorIndex, self.size) = (d.serviceID, d.site, d.name, d.colorIndex, size)
    }

    var body: some View {
        if let service = ServiceCatalog.find(serviceID) {
            ServiceTile(service, size: size)
        } else if let site, let picture = icons.picture(site) {
            ServiceTile(picture, size: size)
        } else {
            ServiceTile(name: name.isEmpty ? "?" : name, colorIndex: colorIndex, size: size)
        }
    }
}

/// A service's mark, a picture, or a letter on a colour from the palette, as an app icon.
struct ServiceTile: View {
    enum Look {
        case service(Service)
        case picture(CGImage)
        case letter(String, colorIndex: Int)
    }

    let look: Look
    var size: CGFloat = 28

    init(_ service: Service, size: CGFloat = 28) {
        look = .service(service)
        self.size = size
    }

    init(name: String, colorIndex: Int, size: CGFloat = 28) {
        look = .letter(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased(), colorIndex: colorIndex)
        self.size = size
    }

    /// A square picture that fills the tile (SiteIcon makes them).
    init(_ picture: CGImage, size: CGFloat = 28) {
        look = .picture(picture)
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)
        ZStack {
            shape.fill(Color(hex: background))
            mark
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        // White tiles need an edge on white paper, black ones on dark paper.
        .overlay(shape.strokeBorder(Color.black.opacity(0.07), lineWidth: 0.5))
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private var background: UInt32 {
        switch look {
        case .service(let s): return s.tile
        case .picture: return 0xFFFFFF
        case .letter(_, let i): return Theme.palette[((i % Theme.palette.count) + Theme.palette.count) % Theme.palette.count]
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch look {
        case .letter(let text, _):
            letters(text, fill: 0xFFFFFF)
        case .picture(let picture):
            Image(decorative: picture, scale: 1).resizable().interpolation(.high)
        case .service(let service):
            switch service.art {
            case .letters(let text, let fill):
                letters(text, fill: fill)
            case .symbol(let name, let fill):
                Image(systemName: name)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(Color(hex: fill))
            case .shapes(let shapes, let width, let height, let scale):
                let unit = size * scale / max(width, height)
                ZStack {
                    ForEach(Array(shapes.enumerated()), id: \.offset) { i, shape in
                        ServicePaths.path(service.id, i, shape.d)
                            .transform(CGAffineTransform(scaleX: unit, y: unit))
                            .fill(Color(hex: shape.fill))
                    }
                }
                .frame(width: width * unit, height: height * unit)
            }
        }
    }

    private func letters(_ text: String, fill: UInt32) -> some View {
        Text(text)
            .font(.system(size: size * (text.count > 1 ? 0.44 : 0.54), weight: .bold))
            .foregroundStyle(Color(hex: fill))
    }
}

/// Icon shapes are parsed once.
@MainActor
private enum ServicePaths {
    private static var cache: [String: Path] = [:]

    static func path(_ id: String, _ index: Int, _ d: String) -> Path {
        let key = "\(id)/\(index)"
        if let known = cache[key] { return known }
        let path = Path(SVGPath.cgPath(d))
        cache[key] = path
        return path
    }
}

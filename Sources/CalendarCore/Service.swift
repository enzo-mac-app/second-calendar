import Foundation

/// A service people subscribe to, with its name in the three languages and how to draw its tile.
/// The list is Data/services.json, compiled in by Scripts/update-services.sh.
public struct Service: Identifiable, Sendable {
    public enum Art: Sendable {
        /// SVG paths in a `width` × `height` box, filling `scale` of the tile.
        case shapes([Shape], width: Double, height: Double, scale: Double)
        case letters(String, fill: UInt32)
        /// An SF Symbol, for things that aren't a brand (rent, phone plan).
        case symbol(String, fill: UInt32)
    }

    public struct Shape: Sendable {
        public let fill: UInt32
        public let d: String
    }

    public let id: String
    let names: [AppLanguage: String]
    let keywords: [String]
    /// The countries where it is offered first.
    let topIn: Set<Region>
    /// The tile's background, 0xRRGGBB.
    public let tile: UInt32
    public let art: Art

    public func name(_ lang: AppLanguage) -> String { names[lang] ?? id }
}

public enum ServiceCatalog {
    public static var all: [Service] { BundledServices.all }
    private static let byID = Dictionary(uniqueKeysWithValues: BundledServices.all.map { ($0.id, $0) })

    public static func find(_ id: String?) -> Service? { id.flatMap { byID[$0] } }

    /// Everything, with what's popular in `region` first.
    public static func suggestions(for region: Region) -> [Service] {
        all.filter { $0.topIn.contains(region) } + all.filter { !$0.topIn.contains(region) }
    }

    /// Services matching what was typed: names that start with it first, then names and search words containing it.
    public static func search(_ text: String, region: Region) -> [Service] {
        let query = fold(text)
        guard !query.isEmpty else { return suggestions(for: region) }
        var starts: [Service] = [], contains: [Service] = []
        for service in suggestions(for: region) {
            let names = Set(service.names.values).map(fold)
            if names.contains(where: { $0.hasPrefix(query) }) {
                starts.append(service)
            } else if (names + service.keywords.map(fold)).contains(where: { $0.contains(query) }) {
                contains.append(service)
            }
        }
        return starts + contains
    }

    /// The service whose name is exactly this, in any language.
    public static func named(_ text: String) -> Service? {
        let query = fold(text)
        return all.first { $0.names.values.contains { fold($0) == query } }
    }

    /// Ignores case, width, accents and spaces: "ｎｅｔ flix" finds Netflix.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
    }
}

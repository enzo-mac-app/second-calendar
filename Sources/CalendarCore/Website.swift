import Foundation

/// A website the way people type it: "example.org", "www.example.org/pricing", "https://example.org/".
public struct Website: Hashable, Sendable {
    /// Without "https://" and without a slash at the end. This is what is kept with the subscription.
    public let text: String
    public let host: String
    public let url: URL

    /// Nil if it doesn't look like a website. A name ("example"), a price ("12.99") and a mail address don't.
    public init?(_ typed: String) {
        // A Chinese keyboard types 。 for the dot.
        let dots = typed.replacingOccurrences(of: "。", with: ".")
        var rest = (dots.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? dots)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let slashes = rest.range(of: "://") {
            guard ["http", "https"].contains(rest[..<slashes.lowerBound].lowercased()) else { return nil }
            rest = String(rest[slashes.upperBound...])
        }
        let end = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        let host = rest[..<end].lowercased()
        var path = String(rest[end...])
        while path.hasSuffix("/") { path.removeLast() }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, let last = labels.last, last.count > 1, last.contains(where: \.isLetter),
              labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              !path.contains(where: \.isWhitespace),
              let url = URL(string: "https://\(host)\(path)") else { return nil }
        self.host = host
        self.url = url
        text = host + path
    }

    /// A first guess at what it's called: "Example" for app.example.org, "Foo" for www.foo.co.uk.
    public var name: String {
        var labels = host.split(separator: ".").map(String.init)
        let country = labels.removeLast().count == 2
        if country, labels.count > 1, let second = labels.last, ["co", "com", "net", "org", "gov", "edu", "ac", "ne", "or"].contains(second) {
            labels.removeLast()
        }
        guard let name = labels.last else { return host }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// A file name for its icon. The page only counts if there is one: "example.org", "example.com-1f0c…" for example.com/a.
    public var fileName: String {
        guard text != host else { return host }
        // FNV-1a: the same on every launch, unlike hashValue.
        let hash = text.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return host + "-" + String(hash, radix: 16)
    }
}

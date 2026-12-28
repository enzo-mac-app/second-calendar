import AppKit
import Foundation
import ImageIO

/// Gets a website's icon and turns it into a square picture for a tile.
///
/// Only the site itself is asked, the way a browser does it: its page says where the icons are. No icon service in
/// between, which would learn what people subscribe to.
public enum SiteIcon {
    /// The finished tile, or nil if the site can't be reached or has nothing usable.
    public static func fetch(_ site: Website) async -> CGImage? {
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var page = await get(site.url, limit: 3_000_000, session)
        if page == nil, !site.host.hasPrefix("www."), let other = Website("www." + site.text) {
            page = await get(other.url, limit: 3_000_000, session)
        }
        guard let page else { return nil }
        // The address of a picture works too.
        if let direct = picture(page.data) { return tile(direct) }

        let found = links(in: String(decoding: page.data, as: UTF8.self), page: page.url)
        var icons = found.icons
        if !icons.contains(where: { $0.rank >= Link.good }), let manifest = found.manifest,
           let file = await get(manifest, limit: 1_000_000, session) {
            icons += manifestIcons(file.data, manifest: file.url)
        }
        // Where browsers and iPhones look when the page says nothing.
        icons += ["/apple-touch-icon.png", "/favicon.ico"].compactMap { path in
            URL(string: path, relativeTo: page.url).map { Link(url: $0.absoluteURL, size: 0, isForHomeScreen: path.contains("touch")) }
        }

        let giveUp = Date().addingTimeInterval(20)
        var asked = Set<URL>()
        var small: (tile: CGImage, width: Int)?
        for link in icons.sorted(by: { $0.rank > $1.rank }) where asked.insert(link.url).inserted {
            if asked.count > 8 || Date() > giveUp { break }
            guard let file = await get(link.url, limit: 5_000_000, session), let image = picture(file.data), let tile = tile(image) else { continue }
            if min(image.width, image.height) >= 64 { return tile }
            if image.width > small?.width ?? 0 { small = (tile, image.width) }
        }
        return small?.tile
    }

    private static var configuration: URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 20
        c.httpShouldSetCookies = false
        c.httpAdditionalHeaders = [
            // Many sites answer nothing but a browser.
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15 SecondCalendar",
            "Accept": "text/html,application/xhtml+xml,image/png,image/svg+xml,image/*;q=0.9,*/*;q=0.8",
        ]
        return c
    }

    /// Whatever the server sends, error pages included: those name the site's icons as well.
    private static func get(_ url: URL, limit: Int, _ session: URLSession) async -> (data: Data, url: URL)? {
        if url.scheme == "data" { return (try? Data(contentsOf: url)).map { ($0, url) } }
        guard url.scheme == "https", let (bytes, response) = try? await session.bytes(from: url),
              response.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        data.reserveCapacity(max(0, Int(response.expectedContentLength)))
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit { break }
            }
        } catch { return nil }
        return (data, response.url ?? url)
    }

    // MARK: What the page says

    struct Link: Equatable {
        var url: URL
        /// Its width in pixels as far as the page says; 0 if it doesn't.
        var size: Int
        /// Made to fill a rounded square, like a tile here.
        var isForHomeScreen: Bool

        static let good = 1000
        /// The higher, the earlier it is tried.
        var rank: Int {
            if isForHomeScreen { return (size == 0 || size >= 100 ? Self.good : 200) + min(size, 512) }
            return (size >= 96 ? 500 : 0) + min(size, 512)
        }
    }

    static func links(in html: String, page: URL) -> (icons: [Link], manifest: URL?) {
        var icons: [Link] = []
        var manifest: URL?
        var base = page
        for tag in matches(#"<(?:link|base)\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, in: html) {
            var attributes: [String: String] = [:]
            for part in groups(#"([a-zA-Z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, in: tag[0]) {
                attributes[part[0].lowercased()] = part[1...].first { !$0.isEmpty }?.replacingOccurrences(of: "&amp;", with: "&")
            }
            guard let href = attributes["href"]?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty else { continue }
            if tag[0].lowercased().hasPrefix("<base") {
                base = URL(string: href, relativeTo: page)?.absoluteURL ?? page
                continue
            }
            guard let rel = attributes["rel"]?.lowercased().split(whereSeparator: \.isWhitespace),
                  let url = secure(URL(string: href, relativeTo: base)) else { continue }
            if rel.contains("manifest") {
                manifest = url
            } else if rel.contains("icon") || rel.contains(where: { $0.hasPrefix("apple-touch-icon") }) {
                let isVector = attributes["type"]?.contains("svg") == true || url.path.hasSuffix(".svg") || href.hasPrefix("data:image/svg")
                icons.append(Link(url: url, size: size(attributes["sizes"]) ?? (isVector ? 256 : 0), isForHomeScreen: !rel.contains("icon")))
            }
        }
        return (icons, manifest)
    }

    static func manifestIcons(_ data: Data, manifest: URL) -> [Link] {
        struct File: Decodable {
            struct Icon: Decodable { let src: String; let sizes: String?; let purpose: String? }
            let icons: [Icon]?
        }
        return ((try? JSONDecoder().decode(File.self, from: data))?.icons ?? []).compactMap { icon in
            guard icon.purpose != "monochrome", let url = secure(URL(string: icon.src, relativeTo: manifest)) else { return nil }
            return Link(url: url, size: size(icon.sizes) ?? 0, isForHomeScreen: icon.purpose?.contains("maskable") == true)
        }
    }

    /// Old pages still say http:// for what is there with https:// as well.
    private static func secure(_ url: URL?) -> URL? {
        guard let url = url?.absoluteURL, url.scheme == "http" else { return url?.absoluteURL }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        parts?.scheme = "https"
        return parts?.url
    }

    /// The largest of "16x16 32x32"; any size at all counts as 256.
    private static func size(_ sizes: String?) -> Int? {
        guard let sizes = sizes?.lowercased(), !sizes.isEmpty else { return nil }
        if sizes.contains("any") { return 256 }
        return sizes.split(separator: " ").compactMap { $0.split(separator: "x").first.flatMap { Int($0) } }.max()
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        let whole = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : whole.substring(with: m.range(at: $0)) }
        }
    }

    private static func groups(_ pattern: String, in text: String) -> [[String]] { matches(pattern, in: text).map { Array($0.dropFirst()) } }

    // MARK: The picture

    /// How large a tile is made, in pixels.
    static let side = 256

    /// The largest picture in a file; an .ico holds several.
    static func picture(_ data: Data) -> CGImage? {
        if let file = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(file) > 0 {
            func width(_ i: Int) -> Int {
                (CGImageSourceCopyPropertiesAtIndex(file, i, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0
            }
            let largest = (0..<CGImageSourceGetCount(file)).max { width($0) < width($1) }!
            guard (1...8192).contains(width(largest)) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(file, largest, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: side * 2,
            ] as CFDictionary)
        }
        // ImageIO doesn't read SVG, AppKit does.
        let start = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        guard start.contains("<svg"), !start.contains("<html"), let vector = NSImage(data: data),
              vector.size.width > 0, vector.size.height > 0 else { return nil }
        let scale = CGFloat(side) / max(vector.size.width, vector.size.height)
        var box = CGRect(x: 0, y: 0, width: vector.size.width * scale, height: vector.size.height * scale)
        return vector.cgImage(forProposedRect: &box, context: nil, hints: nil)
    }

    /// A picture that fills its square is used as it is. A loose logo goes on a plain tile, with room around it.
    static func tile(_ image: CGImage) -> CGImage? {
        guard let look = Pixels(image, side: side), let drawn = look.box(over: 16), min(drawn.width, drawn.height) >= 8 else { return nil }
        guard let context = Pixels.context(width: side, height: side) else { return nil }
        context.interpolationQuality = .high
        let whole = CGRect(x: 0, y: 0, width: side, height: side)

        // Without the clear margin and soft shadow some icons come with.
        if let solid = look.box(over: 128), abs(solid.width - solid.height) <= max(solid.width, solid.height) * 0.08,
           let edge = look.edge(of: solid) {
            if look.isPlain(solid) { return nil }
            // A tiny one would only be a blur at that size.
            if solid.width >= 30 {
                context.setFillColor(edge)
                context.fill(whole)
                context.draw(image, in: look.placing(solid, in: whole))
                return context.makeImage()
            }
        }
        // White logos need a dark tile.
        context.setFillColor(look.isWhite ? CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1) : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(whole)
        let room = CGFloat(side) * (max(drawn.width, drawn.height) > min(drawn.width, drawn.height) * 1.6 ? 0.76 : 0.64)
        let scale = room / max(drawn.width, drawn.height)
        let size = CGSize(width: drawn.width * scale, height: drawn.height * scale)
        let place = CGRect(x: (whole.width - size.width) / 2, y: (whole.height - size.height) / 2, width: size.width, height: size.height)
        context.draw(image, in: look.placing(drawn, in: place))
        return context.makeImage()
    }

    /// A small copy of a picture to look at. Rows count from the top.
    private struct Pixels {
        let width: Int, height: Int
        private var values: [UInt8]

        static func context(width: Int, height: Int) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }

        init?(_ image: CGImage, side: Int) {
            let scale = min(1, CGFloat(side) / CGFloat(max(image.width, image.height, 1)))
            width = max(1, Int(CGFloat(image.width) * scale))
            height = max(1, Int(CGFloat(image.height) * scale))
            guard let context = Self.context(width: width, height: height) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let data = context.data else { return nil }
            values = [UInt8](UnsafeRawBufferPointer(start: data, count: width * height * 4))
        }

        private func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let i = (y * width + x) * 4
            return (Int(values[i]), Int(values[i + 1]), Int(values[i + 2]), Int(values[i + 3]))
        }

        /// What encloses everything less clear than `alpha`.
        func box(over alpha: Int) -> CGRect? {
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where pixel(x, y).a > alpha {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            return maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }

        /// The colour along the sides if it reaches them all, rounded corners aside. Nil for a loose logo.
        func edge(of box: CGRect) -> CGColor? {
            let inset = max(1, box.width * 0.02)
            var sum = (r: 0, g: 0, b: 0), solid = 0, count = 0
            for i in 0...40 {
                let t = 0.25 + 0.5 * CGFloat(i) / 40
                for (x, y) in [(box.minX + t * (box.width - 1), box.minY + inset), (box.minX + t * (box.width - 1), box.maxY - 1 - inset),
                               (box.minX + inset, box.minY + t * (box.height - 1)), (box.maxX - 1 - inset, box.minY + t * (box.height - 1))] {
                    let p = pixel(min(max(Int(x), 0), width - 1), min(max(Int(y), 0), height - 1))
                    count += 1
                    if p.a >= 230 { solid += 1; sum = (sum.r + p.r, sum.g + p.g, sum.b + p.b) }
                }
            }
            guard solid * 100 >= count * 95 else { return nil }
            func part(_ v: Int) -> CGFloat { CGFloat(v) / CGFloat(solid) / 255 }
            return CGColor(srgbRed: part(sum.r), green: part(sum.g), blue: part(sum.b), alpha: 1)
        }

        /// One colour all over: a placeholder, not an icon.
        func isPlain(_ box: CGRect) -> Bool {
            let first = pixel(Int(box.midX), Int(box.midY))
            for y in stride(from: Int(box.minY + box.height * 0.1), to: Int(box.maxY - box.height * 0.1), by: 1) {
                for x in stride(from: Int(box.minX + box.width * 0.1), to: Int(box.maxX - box.width * 0.1), by: 1) {
                    let p = pixel(x, y)
                    if abs(p.r - first.r) + abs(p.g - first.g) + abs(p.b - first.b) > 24 { return false }
                }
            }
            return true
        }

        /// Most of what is drawn is white or nearly so.
        var isWhite: Bool {
            var white = 0, drawn = 0
            for y in 0..<height {
                for x in 0..<width {
                    let p = pixel(x, y)
                    guard p.a > 128 else { continue }
                    drawn += 1
                    if min(p.r, p.g, p.b) * 255 >= 232 * p.a { white += 1 }
                }
            }
            return white * 2 > drawn
        }

        /// Where to draw the whole picture so that `part` of it ends up in `place` (which counts from the bottom, as CoreGraphics does).
        func placing(_ part: CGRect, in place: CGRect) -> CGRect {
            let sx = place.width / part.width, sy = place.height / part.height
            return CGRect(x: place.minX - part.minX * sx, y: place.minY - (CGFloat(height) - part.maxY) * sy,
                          width: CGFloat(width) * sx, height: CGFloat(height) * sy)
        }
    }

    public static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    /// Reads back what `png` wrote.
    public static func image(at file: URL) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

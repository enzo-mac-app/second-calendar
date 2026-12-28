import CoreGraphics
import XCTest
@testable import CalendarCore

final class WebsiteTests: XCTestCase {
    func testWhatPeopleType() {
        for (typed, text) in [
            ("example.org", "example.org"), ("  EXAMPLE.org ", "example.org"), ("https://example.org/", "example.org"), ("http://www.example.org", "www.example.org"),
            ("example。org", "example.org"), ("ｅｘａｍｐｌｅ．ｏｒｇ", "example.org"), ("example.com/A/b/", "example.com/A/b"), ("HTTPS://Example.com?x=1", "example.com?x=1"),
        ] {
            XCTAssertEqual(Website(typed)?.text, text, typed)
        }
        XCTAssertEqual(Website("Example.com/a")?.url.absoluteString, "https://example.com/a")
        XCTAssertEqual(Website("例子.中国")?.host, "例子.中国")
        for typed in ["", "example", "12.99", "1.2.3.4", "e.g", "me@example.com", "two words.com", "ftp://example.com", "javascript:alert(1)", "a..com",
                      ".com", "example.", "localhost", "https://", "example.com/a b"] {
            XCTAssertNil(Website(typed), typed)
        }
    }

    func testNames() {
        for (typed, name) in [("example.org", "Example"), ("www.foo.co.uk", "Foo"), ("app.example.org/login", "Example"), ("nicovideo.jp", "Nicovideo"),
                              ("t.co", "T"), ("co.uk", "Co"), ("cloud.tencent.com", "Tencent"), ("www.com", "Www")] {
            XCTAssertEqual(Website(typed)?.name, name, typed)
        }
        XCTAssertEqual(Website("example.org")?.fileName, "example.org")
        // A page of its own gets a picture of its own, under the same name every time.
        XCTAssertEqual(Website("example.com/a")?.fileName, Website("https://example.com/a/")?.fileName)
        XCTAssertNotEqual(Website("example.com/a")?.fileName, Website("example.com/b")?.fileName)
        XCTAssertFalse(Website("example.com/a/b")!.fileName.contains("/"))
    }

    func testKeptWithTheSubscription() throws {
        let day = YMD(2025, 1, 1)
        let s = Subscription(name: "Example", website: "example.org", amount: 5, currency: "USD", firstCharge: day)
        let back = try SubscriptionFile.decode(SubscriptionFile(subscriptions: [s]).encoded()).subscriptions[0]
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.site?.host, "example.org")
        // Files from before there were websites.
        let old = try SubscriptionFile(subscriptions: [Subscription(name: "Example", amount: 5, currency: "USD", firstCharge: day)]).encoded()
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("website"))
        XCTAssertNil(try SubscriptionFile.decode(old).subscriptions[0].site)
    }
}

final class SiteIconTests: XCTestCase {
    private let page = URL(string: "https://example.com/en/start")!

    private func order(_ html: String) -> [String] {
        SiteIcon.links(in: html, page: page).icons.sorted { $0.rank > $1.rank }.map(\.url.absoluteString)
    }

    func testLinksInAPage() {
        XCTAssertEqual(order("""
            <head><link rel="stylesheet" href="/icon.css"><link rel=icon href=/favicon.ico>
            <LINK REL='shortcut icon' HREF='//cdn.example.com/32.png' sizes="16x16 32x32">
            <link rel="icon" type="image/svg+xml" href="logo.svg?a=1&amp;b=2">
            <link rel="mask-icon" href="/mask.svg" color="#000"><link href="/touch.png" rel="apple-touch-icon" sizes="180x180">
            <link data-x="a>b" rel="apple-touch-icon-precomposed" href="/57.png" sizes="57x57"/></head>
            """), ["https://example.com/touch.png", "https://example.com/en/logo.svg?a=1&b=2", "https://example.com/57.png",
                   "https://cdn.example.com/32.png", "https://example.com/favicon.ico"])
        XCTAssertEqual(order(#"<base href="https://static.example.com/x/"><link rel="icon" href="i.png">"#), ["https://static.example.com/x/i.png"])
        XCTAssertEqual(order(#"<link rel="icon" href="http://example.com/a.png">"#), ["https://example.com/a.png"])
        XCTAssertEqual(order(#"<link rel="icon"><link rel="icon" href=""><p>no icon</p>"#), [])
        XCTAssertEqual(SiteIcon.links(in: #"<link rel="manifest" href="/site.webmanifest">"#, page: page).manifest?.path, "/site.webmanifest")
    }

    func testManifest() {
        let file = #"{"name":"x","icons":[{"src":"a.png","sizes":"192x192"},{"src":"/b.png","sizes":"512x512","purpose":"any maskable"},{"src":"c.png","purpose":"monochrome"}]}"#
        let icons = SiteIcon.manifestIcons(Data(file.utf8), manifest: URL(string: "https://example.com/m/site.json")!)
        XCTAssertEqual(icons.map(\.url.absoluteString), ["https://example.com/m/a.png", "https://example.com/b.png"])
        XCTAssertGreaterThan(icons[1].rank, icons[0].rank)
        XCTAssertEqual(SiteIcon.manifestIcons(Data("<html>".utf8), manifest: page), [])
    }

    /// Draws a picture; counted from the bottom left.
    private func picture(_ side: Int, _ height: Int? = nil, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: side, height: height ?? side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        return c.makeImage()!
    }

    private func color(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    /// The colour at a place given in parts of the tile, from the top left.
    private func hex(_ image: CGImage?, _ x: CGFloat, _ y: CGFloat) -> String {
        guard let image else { return "none" }
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        let side = CGFloat(image.width)
        c.draw(image, in: CGRect(x: -(x * side).rounded(), y: -((1 - y) * side).rounded(), width: side, height: side))
        return String(format: "%02X%02X%02X", p[0], p[1], p[2])
    }

    func testPictureThatFillsItsSquare() {
        // Rounded corners and a clear margin, red at the top and blue at the bottom.
        let icon = picture(200) { c in
            c.addPath(CGPath(roundedRect: CGRect(x: 20, y: 20, width: 160, height: 160), cornerWidth: 36, cornerHeight: 36, transform: nil))
            c.clip()
            c.setFillColor(color(0xFF0000)); c.fill(CGRect(x: 0, y: 100, width: 200, height: 100))
            c.setFillColor(color(0x0000FF)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let tile = SiteIcon.tile(icon)
        XCTAssertEqual(tile?.width, 256)
        XCTAssertEqual(tile?.height, 256)
        XCTAssertEqual(hex(tile, 0.5, 0.02), "FF0000")
        XCTAssertEqual(hex(tile, 0.02, 0.4), "FF0000")
        XCTAssertEqual(hex(tile, 0.5, 0.97), "0000FF")
        // The corners are filled in, not white.
        XCTAssertNotEqual(hex(tile, 0.005, 0.005), "FFFFFF")
    }

    func testLooseLogo() {
        // Off centre, so it has to be put in the middle: green, on a clear ground.
        let tile = SiteIcon.tile(picture(200) { c in
            c.setFillColor(color(0x00AA00)); c.fillEllipse(in: CGRect(x: 0, y: 120, width: 80, height: 80))
        })
        XCTAssertEqual(hex(tile, 0.5, 0.5), "00AA00")
        XCTAssertEqual(hex(tile, 0.5, 0.21), "00AA00")
        XCTAssertEqual(hex(tile, 0.5, 0.79), "00AA00")
        for (x, y) in [(0.05, 0.05), (0.5, 0.1), (0.5, 0.9), (0.1, 0.5), (0.9, 0.5)] { XCTAssertEqual(hex(tile, x, y), "FFFFFF", "\(x) \(y)") }
        // A white one would vanish on white.
        let white = SiteIcon.tile(picture(200) { c in c.setFillColor(color(0xFFFFFF)); c.fillEllipse(in: CGRect(x: 0, y: 0, width: 200, height: 200)) })
        XCTAssertEqual(hex(white, 0.5, 0.5), "FFFFFF")
        XCTAssertEqual(hex(white, 0.05, 0.05), "1C1C1F")
        // Wide ones may be a little wider.
        let wide = SiteIcon.tile(picture(300, 60) { c in c.setFillColor(color(0x222222)); c.fill(CGRect(x: 0, y: 0, width: 300, height: 60)) })
        XCTAssertEqual(hex(wide, 0.14, 0.5), "222222")
        XCTAssertEqual(hex(wide, 0.5, 0.3), "FFFFFF")
    }

    func testNothingToSee() {
        XCTAssertNil(SiteIcon.tile(picture(64) { _ in }))
        XCTAssertNil(SiteIcon.tile(picture(64) { c in c.setFillColor(color(0x3366FF)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) }))
        XCTAssertNil(SiteIcon.tile(picture(1) { c in c.setFillColor(color(0)); c.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }))
        XCTAssertNil(SiteIcon.picture(Data("<!doctype html><html><svg></svg></html>".utf8)))
        XCTAssertNil(SiteIcon.picture(Data()))
    }

    func testReadsVectorsAndItsOwnFiles() throws {
        let svg = ##"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="#ff6600" d="M0 0h24v24H0z"/><path fill="#fff" d="M8 8h8v8H8z"/></svg>"##
        let tile = try XCTUnwrap(SiteIcon.picture(Data(svg.utf8)).flatMap(SiteIcon.tile))
        XCTAssertEqual(hex(tile, 0.1, 0.1), "FF6600")
        XCTAssertEqual(hex(tile, 0.5, 0.5), "FFFFFF")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(SiteIcon.png(tile)).write(to: file)
        XCTAssertEqual(hex(SiteIcon.image(at: file), 0.1, 0.1), "FF6600")
        XCTAssertNil(SiteIcon.image(at: file.appendingPathExtension("gone")))
    }
}

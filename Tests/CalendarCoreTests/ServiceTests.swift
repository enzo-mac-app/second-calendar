import XCTest
@testable import CalendarCore

final class SVGPathTests: XCTestCase {
    func testCommands() {
        // A square drawn with every kind of straight line.
        let square = SVGPath.cgPath("M2 2h8V10H2z")
        XCTAssertEqual(square.boundingBoxOfPath, CGRect(x: 2, y: 2, width: 8, height: 8))
        XCTAssertTrue(square.contains(CGPoint(x: 5, y: 5)))
        XCTAssertFalse(square.contains(CGPoint(x: 1, y: 5)))
        // Relative, run-together numbers, implicit repeats.
        let packed = SVGPath.cgPath("m1 1 4 0 0 4-4 0z")
        XCTAssertEqual(packed.boundingBoxOfPath, CGRect(x: 1, y: 1, width: 4, height: 4))
        XCTAssertEqual(SVGPath.cgPath("M0 0l.5.5L1-1").boundingBoxOfPath, CGRect(x: 0, y: -1, width: 1, height: 1.5))
        XCTAssertEqual(SVGPath.cgPath("M0 0L1e1 2E0").boundingBoxOfPath, CGRect(x: 0, y: 0, width: 10, height: 2))
    }

    func testArcs() {
        // A circle from two half arcs, with the flags run together as minifiers write them.
        for d in ["M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20z", "M12 2a10 10 0 100 20 10 10 0 000-20z"] {
            let box = SVGPath.cgPath(d).boundingBoxOfPath
            XCTAssertEqual(box.minX, 2, accuracy: 0.02, d)
            XCTAssertEqual(box.maxX, 22, accuracy: 0.02, d)
            XCTAssertEqual(box.minY, 2, accuracy: 0.02, d)
            XCTAssertEqual(box.maxY, 22, accuracy: 0.02, d)
        }
        // Radii too small for the distance are scaled up.
        let box = SVGPath.cgPath("M0 0A1 1 0 0 1 10 0").boundingBoxOfPath
        XCTAssertEqual(box.height, 5, accuracy: 0.02)
    }

    func testCurves() {
        // S and T reflect the previous control point: this wave is symmetric about y = 0.
        let wave = SVGPath.cgPath("M0 0C0 4 4 4 4 0S8-4 8 0").boundingBoxOfPath
        XCTAssertEqual(wave.minY, -3, accuracy: 0.02)
        XCTAssertEqual(wave.maxY, 3, accuracy: 0.02)
        let quads = SVGPath.cgPath("M0 0Q2 4 4 0T8 0").boundingBoxOfPath
        XCTAssertEqual(quads.minY, -2, accuracy: 0.02)
        XCTAssertEqual(quads.maxY, 2, accuracy: 0.02)
    }
}

final class ServiceTests: XCTestCase {
    func testEveryServiceCanBeDrawn() {
        XCTAssertGreaterThan(ServiceCatalog.all.count, 100)
        XCTAssertEqual(Set(ServiceCatalog.all.map(\.id)).count, ServiceCatalog.all.count)
        for service in ServiceCatalog.all {
            for lang in AppLanguage.allCases { XCTAssertFalse(service.name(lang).isEmpty, service.id) }
            switch service.art {
            case .letters(let text, _):
                XCTAssertTrue((1...3).contains(text.count), service.id)
            case .symbol(let name, _):
                XCTAssertFalse(name.isEmpty, service.id)
            case .shapes(let shapes, let width, let height, let scale):
                XCTAssertFalse(shapes.isEmpty, service.id)
                XCTAssertTrue((0.3...1).contains(scale), service.id)
                let box = CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: -0.2, dy: -0.2)
                for shape in shapes {
                    let path = SVGPath.cgPath(shape.d)
                    XCTAssertFalse(path.isEmpty, service.id)
                    XCTAssertTrue(box.contains(path.boundingBoxOfPath), "\(service.id): \(path.boundingBoxOfPath)")
                }
            }
        }
    }

    func testSearch() {
        XCTAssertEqual(ServiceCatalog.search("net flix", region: .cn).first?.id, "netflix")
        XCTAssertEqual(ServiceCatalog.search("Ｎｅｔ", region: .us).first?.id, "netflix")
        XCTAssertEqual(ServiceCatalog.search("奈飞", region: .cn).first?.id, "netflix")
        XCTAssertTrue(ServiceCatalog.search("no such thing at all", region: .us).isEmpty)
        XCTAssertEqual(ServiceCatalog.search(" ", region: .us).count, ServiceCatalog.all.count)
        XCTAssertEqual(ServiceCatalog.named("netflix")?.id, "netflix")
        XCTAssertNil(ServiceCatalog.named("netfli"))
        XCTAssertNil(ServiceCatalog.find(nil))
        for region in Region.allCases {
            let suggested = ServiceCatalog.suggestions(for: region)
            XCTAssertEqual(suggested.count, ServiceCatalog.all.count)
            XCTAssertTrue(suggested.prefix(12).allSatisfy { $0.topIn.contains(region) })
        }
    }
}

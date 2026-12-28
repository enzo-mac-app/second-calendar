import XCTest
@testable import CalendarCore

final class YMDCodingTests: XCTestCase {
    func testSavedAsPlainText() throws {
        let data = try JSONEncoder().encode([YMD(2026, 3, 9)])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "[\"2026-03-09\"]")
        XCTAssertEqual(try JSONDecoder().decode([YMD].self, from: data), [YMD(2026, 3, 9)])
        XCTAssertThrowsError(try JSONDecoder().decode([YMD].self, from: Data("[\"2026-02-30\"]".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([YMD].self, from: Data("[\"soon\"]".utf8)))
    }

    func testAddingMonthsStaysInTheMonth() {
        XCTAssertEqual(YMD(2026, 1, 31).adding(months: 1), YMD(2026, 2, 28))
        XCTAssertEqual(YMD(2027, 12, 31).adding(months: 2), YMD(2028, 2, 29))
        XCTAssertEqual(YMD(2026, 11, 30).adding(months: 3), YMD(2027, 2, 28))
        XCTAssertEqual(YMD(2026, 1, 15).adding(months: -1), YMD(2025, 12, 15))
    }

    func testWholeWeeks() {
        // February 2027 starts on a Monday and has 28 days.
        XCTAssertEqual(MonthGrid.wholeWeeks(year: 2027, month: 2, firstWeekday: 2).count, 28)
        XCTAssertEqual(MonthGrid.wholeWeeks(year: 2027, month: 2, firstWeekday: 1).count, 35)
        XCTAssertEqual(MonthGrid.wholeWeeks(year: 2026, month: 12, firstWeekday: 2).count, 35)
        // August 2026 starts on a Saturday.
        let august = MonthGrid.wholeWeeks(year: 2026, month: 8, firstWeekday: 2)
        XCTAssertEqual(august.count, 42)
        XCTAssertEqual(august.first, YMD(2026, 7, 27))
        XCTAssertEqual(august.last, YMD(2026, 9, 6))
        // Every month, both ways: whole weeks, holding every day of the month, no spare week.
        for i in 0..<240 {
            let first = YMD(2020, 1, 1).month(offset: i)
            for start in [1, 2] {
                let days = MonthGrid.wholeWeeks(year: first.year, month: first.month, firstWeekday: start)
                XCTAssertEqual(days.count % 7, 0)
                XCTAssertEqual(days.filter { $0.month == first.month }.count, YMD.daysInMonth(year: first.year, month: first.month))
                XCTAssertTrue(days.prefix(7).contains { $0.month == first.month })
                XCTAssertTrue(days.suffix(7).contains { $0.month == first.month })
            }
        }
    }
}

final class SubscriptionTests: XCTestCase {
    func make(_ first: YMD, _ cycle: BillingCycle = .monthly, stoppedOn: YMD? = nil, name: String = "Test",
              amount: Decimal = 10, currency: String = "USD") -> Subscription {
        Subscription(name: name, amount: amount, currency: currency, cycle: cycle, firstCharge: first, stoppedOn: stoppedOn)
    }

    func testMonthlyOnThe31stComesBackToThe31st() {
        let s = make(YMD(2026, 1, 31))
        XCTAssertEqual(s.charges(from: YMD(2026, 1, 1), through: YMD(2026, 5, 31)),
                       [YMD(2026, 1, 31), YMD(2026, 2, 28), YMD(2026, 3, 31), YMD(2026, 4, 30), YMD(2026, 5, 31)])
        XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 3, 1)), YMD(2026, 3, 31))
        XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 2, 28)), YMD(2026, 2, 28))
    }

    func testNothingBeforeTheFirstCharge() {
        let s = make(YMD(2026, 12, 18))
        XCTAssertEqual(s.charges(from: YMD(2026, 1, 1), through: YMD(2026, 12, 17)), [])
        XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 1, 1)), YMD(2026, 12, 18))
        XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 12, 19)), YMD(2027, 1, 18))
    }

    func testOtherCycles() {
        XCTAssertEqual(make(YMD(2026, 12, 2), .weekly).charges(from: YMD(2026, 12, 9), through: YMD(2026, 12, 31)),
                       [YMD(2026, 12, 9), YMD(2026, 12, 16), YMD(2026, 12, 23), YMD(2026, 12, 30)])
        XCTAssertEqual(make(YMD(2026, 11, 30), .quarterly).charges(from: YMD(2026, 12, 1), through: YMD(2027, 12, 31)),
                       [YMD(2027, 2, 28), YMD(2027, 5, 30), YMD(2027, 8, 30), YMD(2027, 11, 30)])
        XCTAssertEqual(make(YMD(2026, 8, 31), .halfYearly).nextCharge(onOrAfter: YMD(2026, 9, 1)), YMD(2027, 2, 28))
        // 29 February: the 28th in ordinary years.
        XCTAssertEqual(make(YMD(2028, 2, 29), .yearly).charges(from: YMD(2028, 1, 1), through: YMD(2032, 12, 31)),
                       [YMD(2028, 2, 29), YMD(2029, 2, 28), YMD(2030, 2, 28), YMD(2031, 2, 28), YMD(2032, 2, 29)])
        XCTAssertEqual(make(YMD(2026, 1, 1), BillingCycle(.week, 2)).nextCharge(onOrAfter: YMD(2026, 1, 16)), YMD(2026, 1, 29))
        XCTAssertEqual(make(YMD(2026, 1, 1), BillingCycle(.year, 2)).nextCharge(onOrAfter: YMD(2026, 1, 2)), YMD(2028, 1, 1))
    }

    /// Whatever the cycle and the day asked about, the answer is the earliest charge that isn't before it.
    func testNextChargeAgreesWithCountingUp() {
        let cycles: [BillingCycle] = BillingCycle.presets + [BillingCycle(.week, 3), BillingCycle(.month, 5), BillingCycle(.year, 3)]
        for cycle in cycles {
            for first in [YMD(2026, 1, 31), YMD(2026, 2, 28), YMD(2024, 2, 29), YMD(2026, 12, 1)] {
                let s = make(first, cycle)
                let all = (0..<200).map(s.charge)
                XCTAssertEqual(all, all.sorted())
                for offset in stride(from: -40, through: 900, by: 13) {
                    let day = first.adding(days: offset)
                    XCTAssertEqual(s.nextCharge(onOrAfter: day), all.first { $0 >= day }, "\(cycle) from \(first), asked \(day)")
                }
            }
        }
    }

    func testStopped() {
        let s = make(YMD(2026, 10, 5), stoppedOn: YMD(2026, 12, 5))
        XCTAssertTrue(s.isStopped)
        XCTAssertEqual(s.charges(from: YMD(2026, 1, 1), through: YMD(2027, 12, 31)), [YMD(2026, 10, 5), YMD(2026, 11, 5)])
        XCTAssertNil(s.nextCharge(onOrAfter: YMD(2026, 11, 6)))
        XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 11, 1)), YMD(2026, 11, 5))
    }

    func testBillsOfAMonthAreInOrder() {
        let list = [make(YMD(2026, 12, 21), name: "Figma"), make(YMD(2026, 11, 2), name: "Notion"),
                    make(YMD(2026, 12, 21), name: "dropbox"), make(YMD(2027, 1, 4), name: "Later")]
        let bills = Ledger.bills(list, inMonthOf: YMD(2026, 12, 25))
        XCTAssertEqual(bills.map(\.subscription.name), ["Notion", "dropbox", "Figma"])
        XCTAssertEqual(bills.map(\.day), [YMD(2026, 12, 2), YMD(2026, 12, 21), YMD(2026, 12, 21)])
        XCTAssertEqual(Set(bills.map(\.id)).count, 3)
    }

    /// The amounts in the video this page is modelled on.
    func testTotalsInOneCurrency() {
        let december = [make(YMD(2026, 12, 18), amount: Decimal(string: "12.99")!), make(YMD(2026, 12, 21), amount: 16),
                        make(YMD(2026, 12, 24), amount: Decimal(string: "11.99")!), make(YMD(2026, 12, 28), amount: Decimal(string: "17.99")!)]
        let total = Ledger.total(Ledger.bills(december, inMonthOf: YMD(2026, 12, 1)), in: "USD", rates: .bundled)
        XCTAssertEqual(total.amount, Decimal(string: "58.97"))
        XCTAssertFalse(total.isConverted)
        XCTAssertEqual(total.missing, [])
    }

    func testTotalsAcrossCurrencies() {
        let rates = ExchangeRates(date: "2026-12-27", perUSD: ["USD": 1, "CNY": 7, "JPY": 140])
        let list = [make(YMD(2026, 12, 1), amount: 10), make(YMD(2026, 12, 1), amount: 25, currency: "CNY"),
                    make(YMD(2026, 12, 1), amount: 1400, currency: "JPY"), make(YMD(2026, 12, 1), amount: 5, currency: "XXX")]
        let total = Ledger.total(Ledger.bills(list, inMonthOf: YMD(2026, 12, 1)), in: "CNY", rates: rates)
        XCTAssertEqual(NSDecimalNumber(decimal: total.amount).doubleValue, 70 + 25 + 70, accuracy: 0.0001)
        XCTAssertTrue(total.isConverted)
        XCTAssertEqual(total.missing, ["XXX"])
    }

    func testYearly() {
        let list = [make(YMD(2026, 1, 1), .monthly, amount: 10), make(YMD(2026, 1, 1), .yearly, amount: 100),
                    make(YMD(2026, 1, 1), .quarterly, amount: 30), make(YMD(2026, 1, 1), .monthly, stoppedOn: YMD(2026, 2, 1), amount: 999)]
        XCTAssertEqual(Ledger.yearly(list, in: "USD", rates: .bundled).amount, 120 + 100 + 120)
    }

    func testReminders() {
        var netflix = make(YMD(2026, 11, 28), name: "Netflix"), rent = make(YMD(2026, 12, 1), name: "Rent"), quiet = make(YMD(2026, 12, 30))
        netflix.remindDaysBefore = 1
        rent.remindDaysBefore = 3
        quiet.remindDaysBefore = nil
        let found = Ledger.reminders([netflix, rent, quiet], from: YMD(2026, 12, 28), through: YMD(2027, 2, 1))
        XCTAssertEqual(found.map(\.day), [YMD(2026, 12, 29), YMD(2027, 1, 27), YMD(2027, 1, 29)])
        XCTAssertEqual(found.map(\.bill.day), [YMD(2027, 1, 1), YMD(2027, 1, 28), YMD(2027, 2, 1)])
        XCTAssertEqual(found.map(\.daysBefore), [3, 1, 3])
        // On the day itself, and nothing once it has been stopped.
        netflix.remindDaysBefore = 0
        XCTAssertEqual(Ledger.reminders([netflix], from: YMD(2026, 12, 28), through: YMD(2026, 12, 28)).map(\.day), [YMD(2026, 12, 28)])
        netflix.stoppedOn = YMD(2026, 12, 20)
        XCTAssertEqual(Ledger.reminders([netflix], from: YMD(2026, 12, 1), through: YMD(2027, 12, 31)), [])
    }

    func testFileRoundTrip() throws {
        var s = make(YMD(2026, 12, 18), .quarterly, amount: Decimal(string: "12.99")!)
        s.serviceID = "spotify"
        s.remindDaysBefore = 1
        let file = SubscriptionFile(subscriptions: [s])
        let data = try file.encoded()
        XCTAssertEqual(try SubscriptionFile.decode(data), file)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"firstCharge\" : \"2026-12-18\""), text)
        XCTAssertTrue(text.contains("12.99"), text)
        XCTAssertThrowsError(try SubscriptionFile.decode(Data("{}".utf8)))
    }

    /// Someone may edit the file: numbers that make no sense must not stop the app.
    func testCycleEditedByHand() throws {
        for (count, expected) in [(0, 1), (-3, 1), (2, 2), (Int.max, 1000)] {
            let text = """
                {"version": 1, "subscriptions": [{"id": "6F1C2B9E-0000-4000-8000-000000000001", "name": "Rent", "colorIndex": 0, "amount": 5,
                "currency": "USD", "cycle": {"unit": "month", "count": \(count)}, "firstCharge": "2026-12-18"}]}
                """
            let s = try XCTUnwrap(SubscriptionFile.decode(Data(text.utf8)).subscriptions.first)
            XCTAssertEqual(s.cycle.count, expected)
            XCTAssertEqual(s.nextCharge(onOrAfter: YMD(2026, 12, 19)), YMD(2026, 12, 18).adding(months: expected))
        }
    }
}

final class MoneyTests: XCTestCase {
    func testText() {
        XCTAssertEqual(Money.text(Decimal(string: "12.9")!, "USD", main: "USD"), "$12.90")
        XCTAssertEqual(Money.text(1490, "JPY", main: "JPY"), "¥1,490")
        XCTAssertEqual(Money.text(Decimal(string: "1234567.891")!, "EUR", main: "USD"), "€1,234,567.89")
        XCTAssertEqual(Money.text(Decimal(string: "0.005")!, "USD", main: "USD"), "$0.01")
        XCTAssertEqual(Money.text(-3, "USD", main: "USD"), "-$3.00")
        XCTAssertEqual(Money.text(3, "XXX", main: "USD"), "XXX 3.00")
    }

    func testYuanAndYenAreToldApart() {
        XCTAssertEqual(Money.text(68, "CNY", main: "CNY"), "¥68.00")
        XCTAssertEqual(Money.text(68, "JPY", main: "CNY"), "JP¥68")
        XCTAssertEqual(Money.text(68, "CNY", main: "JPY"), "CN¥68.00")
        XCTAssertEqual(Money.text(68, "JPY", main: "USD"), "JP¥68")
    }

    func testEditableTextReadsBackTheSame() {
        for (text, code, expected) in [("25", "USD", "25"), ("12.9", "USD", "12.90"), ("1490", "JPY", "1490"), ("1234567.5", "CNY", "1234567.50"),
                                       ("99.5", "JPY", "99.50")] {
            let amount = Decimal(string: text)!
            XCTAssertEqual(Money.editable(amount, code), expected)
            XCTAssertEqual(Money.parse(Money.editable(amount, code)), amount)
        }
    }

    func testParse() {
        let cases: [(String, String?)] = [
            ("12.99", "12.99"), ("1,490", "1490"), ("1,234.5", "1234.5"), ("12,99", "12.99"), ("¥68", "68"),
            ("＄１２．９９", "12.99"), ("12。5", "12.5"), (" 25 ", "25"), (".5", "0.5"), ("7.", "7"), ("0", "0"),
            ("", nil), ("abc", nil), ("1.2.3", nil), (".", nil),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(Money.parse(text), expected.flatMap { Decimal(string: $0) }, text)
        }
    }

    func testEveryCurrencyIsComplete() {
        XCTAssertEqual(Set(Currency.all.map(\.code)).count, Currency.all.count)
        for currency in Currency.all {
            XCTAssertNotNil(ExchangeRates.bundled.perUSD[currency.code], currency.code)
            for lang in AppLanguage.allCases { XCTAssertFalse(currency.name(lang).isEmpty) }
        }
    }

    func testRatesParse() {
        let usd = Currency.all.map { "\"\($0.code.lowercased())\":\($0.code == "USD" ? 1 : 2.5)" }.joined(separator: ",")
        let good = ExchangeRates.parse(Data("{\"date\":\"2026-12-27\",\"usd\":{\(usd),\"btc\":0.00001}}".utf8))
        XCTAssertEqual(good?.date, "2026-12-27")
        XCTAssertEqual(good?.perUSD.count, Currency.all.count)
        XCTAssertEqual(good?.convert(10, from: "USD", to: "CNY"), 25)
        XCTAssertNil(good?.convert(10, from: "USD", to: "XXX"))
        XCTAssertNil(ExchangeRates.parse(Data("{\"date\":\"2026-12-27\",\"usd\":{\"usd\":1}}".utf8)))
        XCTAssertNil(ExchangeRates.parse(Data("<html>".utf8)))
    }
}

import Foundation

/// A currency subscriptions can be priced in.
public struct Currency: Identifiable, Hashable, Sendable {
    /// ISO 4217.
    public let code: String
    let symbol: String
    /// Digits after the decimal point.
    public let digits: Int
    let names: [AppLanguage: String]

    public var id: String { code }
    public func name(_ lang: AppLanguage) -> String { names[lang] ?? code }

    public static func find(_ code: String) -> Currency? { all.first { $0.code == code } }

    private static func c(_ code: String, _ symbol: String, _ digits: Int, _ zh: String, _ en: String, _ ja: String) -> Currency {
        Currency(code: code, symbol: symbol, digits: digits, names: [.zh: zh, .en: en, .ja: ja])
    }

    public static let all: [Currency] = [
        c("USD", "$", 2, "美元", "US Dollar", "米ドル"),
        c("CNY", "¥", 2, "人民币", "Chinese Yuan", "人民元"),
        c("JPY", "¥", 0, "日元", "Japanese Yen", "日本円"),
        c("EUR", "€", 2, "欧元", "Euro", "ユーロ"),
        c("GBP", "£", 2, "英镑", "British Pound", "英ポンド"),
        c("HKD", "HK$", 2, "港币", "Hong Kong Dollar", "香港ドル"),
        c("TWD", "NT$", 0, "新台币", "New Taiwan Dollar", "台湾ドル"),
        c("KRW", "₩", 0, "韩元", "South Korean Won", "韓国ウォン"),
        c("SGD", "S$", 2, "新加坡元", "Singapore Dollar", "シンガポールドル"),
        c("AUD", "A$", 2, "澳元", "Australian Dollar", "豪ドル"),
        c("NZD", "NZ$", 2, "新西兰元", "New Zealand Dollar", "NZドル"),
        c("CAD", "C$", 2, "加元", "Canadian Dollar", "カナダドル"),
        c("CHF", "CHF ", 2, "瑞士法郎", "Swiss Franc", "スイスフラン"),
        c("INR", "₹", 2, "印度卢比", "Indian Rupee", "インドルピー"),
        c("THB", "฿", 2, "泰铢", "Thai Baht", "タイバーツ"),
        c("MYR", "RM", 2, "马来西亚林吉特", "Malaysian Ringgit", "マレーシアリンギット"),
        c("PHP", "₱", 2, "菲律宾比索", "Philippine Peso", "フィリピンペソ"),
        c("TRY", "₺", 2, "土耳其里拉", "Turkish Lira", "トルコリラ"),
        c("BRL", "R$", 2, "巴西雷亚尔", "Brazilian Real", "ブラジルレアル"),
        c("MXN", "MX$", 2, "墨西哥比索", "Mexican Peso", "メキシコペソ"),
    ]
}

public enum Money {
    /// "$", "¥". Yuan and yen share a sign, so the one that isn't your main currency gets a prefix.
    public static func symbol(_ code: String, main: String) -> String {
        if code != main {
            if code == "CNY" && main == "JPY" { return "CN¥" }
            if code == "JPY" { return "JP¥" }
        }
        return Currency.find(code)?.symbol ?? code + " "
    }

    /// "$12.99", "¥1,490". Always the currency's own number of decimals.
    public static func text(_ amount: Decimal, _ code: String, main: String) -> String {
        let sign = amount < 0 ? "-" : ""
        return sign + symbol(code, main: main) + number(abs(amount), digits: Currency.find(code)?.digits ?? 2)
    }

    /// For a text field: no sign, no grouping, and decimals only if there are any ("25", "12.90").
    public static func editable(_ amount: Decimal, _ code: String) -> String {
        var whole = Decimal(), value = amount
        NSDecimalRound(&whole, &value, 0, .down)
        let digits = whole == amount ? 0 : max(2, Currency.find(code)?.digits ?? 2)
        return number(amount, digits: digits).replacingOccurrences(of: ",", with: "")
    }

    static func number(_ amount: Decimal, digits: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.roundingMode = .halfUp
        return f.string(from: amount as NSDecimalNumber) ?? "\(amount)"
    }

    /// Reads what someone typed: "12.99", "1,490", "¥68", full-width digits. Nil if it isn't a price.
    public static func parse(_ text: String) -> Decimal? {
        // A Chinese keyboard types 。 for the decimal point.
        let dots = text.replacingOccurrences(of: "。", with: ".")
        let half = dots.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? dots
        var kept = half.filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        // "12,99" (one comma, then one or two digits, no dot) is a decimal comma; otherwise commas group thousands.
        if !kept.contains("."), let comma = kept.firstIndex(of: ","), kept.lastIndex(of: ",") == comma,
           (1...2).contains(kept.distance(from: comma, to: kept.endIndex) - 1) {
            kept.replaceSubrange(comma...comma, with: ".")
        }
        kept.removeAll { $0 == "," }
        guard kept.contains(where: \.isNumber), kept.filter({ $0 == "." }).count <= 1 else { return nil }
        return Decimal(string: kept, locale: Locale(identifier: "en_US"))
    }
}

/// How much of each currency one US dollar buys.
public struct ExchangeRates: Codable, Equatable, Sendable {
    /// The day the rates are from, "2026-12-27".
    public var date: String
    public var perUSD: [String: Double]

    public init(date: String, perUSD: [String: Double]) {
        self.date = date
        self.perUSD = perUSD
    }

    /// Compiled in, for the first launch and for when the download fails.
    public static let bundled = ExchangeRates(date: "2026-12-27", perUSD: [
        "USD": 1, "CNY": 6.6824, "JPY": 161.92, "EUR": 0.93236, "GBP": 0.78138, "HKD": 7.8398, "TWD": 33.035,
        "KRW": 1333.8, "SGD": 1.2991, "AUD": 1.5338, "NZD": 1.8542, "CAD": 1.4346, "CHF": 0.86166, "INR": 92.911,
        "THB": 33.941, "MYR": 4.1594, "PHP": 64.103, "TRY": 51.627, "BRL": 5.6501, "MXN": 19.849,
    ])

    public func convert(_ amount: Decimal, from: String, to: String) -> Decimal? {
        if from == to { return amount }
        guard let a = perUSD[from], let b = perUSD[to], a > 0, b > 0 else { return nil }
        return amount * Decimal(b) / Decimal(a)
    }

    /// github.com/fawazahmed0/exchange-api (CC0), updated daily: one public file with every currency,
    /// so the request says nothing about which ones you use. jsDelivr is reachable from mainland China.
    static let urls = [
        URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json")!,
        URL(string: "https://latest.currency-api.pages.dev/v1/currencies/usd.min.json")!,
    ]

    static func parse(_ data: Data) -> ExchangeRates? {
        struct File: Decodable { let date: String; let usd: [String: Double] }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        var rates: [String: Double] = [:]
        for currency in Currency.all {
            guard let rate = file.usd[currency.code.lowercased()], rate > 0, rate.isFinite else { return nil }
            rates[currency.code] = rate
        }
        return ExchangeRates(date: file.date, perUSD: rates)
    }

    public static func download(session: URLSession = .shared) async -> ExchangeRates? {
        for url in urls {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("SecondCalendar", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200, let rates = parse(data) else { continue }
            return rates
        }
        return nil
    }
}

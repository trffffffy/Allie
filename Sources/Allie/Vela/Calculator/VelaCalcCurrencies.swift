import DroppyKit
//
//  ThunderstormCalcCurrencies.swift
//  Droppy
//
//  The money the calculator understands: every common ISO 4217 currency by
//  code, symbol and name (in English and in the Mac's language), and the
//  common cryptocurrencies by ticker. Names that point at more than one
//  currency ("franc", "peso", "rupee", "krona", "dinar") and slang ("bucks",
//  "quid") are left out on purpose, so they never answer with a guess.
//  "pound" is both a weight and sterling; the calculator decides by context
//  and units win when nothing says money.
//

import Foundation

enum ThunderstormCalcCurrencies {
    /// What the lexer looks up.
    struct Index: Sendable {
        /// Lowercased names and codes.
        let names: [String: String]
        /// Symbols and codes that only count as written ("$", "CUP").
        let symbols: [String: String]
        /// Lowercased words that are both a unit and a currency.
        let ambiguousWithUnits: [String: String]
        let longest: Int
    }

    /// Cryptocurrencies by ticker, with the names people use.
    static let crypto: [String: [String]] = [
        "ADA": ["cardano", "ada"], "APT": ["aptos"], "ARB": ["arbitrum"], "ATOM": ["cosmos"],
        "AVAX": ["avalanche", "avax"], "BCH": ["bitcoin cash", "bch"], "BNB": ["binance coin", "bnb"],
        "BTC": ["bitcoin", "bitcoins", "btc", "xbt"], "DAI": ["dai"],
        "DOGE": ["dogecoin", "dogecoins", "doge"], "DOT": ["polkadot"], "ETC": ["ethereum classic"],
        "ETH": ["ethereum", "ether", "eth"], "LINK": ["chainlink"],
        "LTC": ["litecoin", "litecoins", "ltc"], "MATIC": ["polygon", "matic"],
        "NEAR": ["near protocol"], "PEPE": ["pepe"], "POL": [], "SHIB": ["shiba inu", "shib"],
        "SOL": ["solana"], "SUI": [], "TON": ["toncoin"], "TRX": ["tron", "trx"], "UNI": ["uniswap"],
        "USDC": ["usd coin", "usdc"], "USDT": ["tether", "usdt"], "XLM": ["stellar lumens", "xlm"],
        "XMR": ["monero", "xmr"], "XRP": ["ripple", "xrp"],
    ]

    static func isCrypto(_ code: String) -> Bool {
        crypto[code] != nil
    }

    /// Codes that are also everyday words ("ALL", "TOP", "CUP", "TRY", "DOT"):
    /// they count only in capitals.
    private static let wordLikeCodes: Set<String> = [
        "ALL", "AMD", "ANG", "APT", "ARB", "ATOM", "BAM", "BIF", "BOB", "COP", "CUP", "CVE", "DAI",
        "DOP", "DOT", "ERN", "ETC", "FJD", "GEL", "HTG", "KES", "LAK", "LINK", "LSL", "MAD", "MOP",
        "MVR", "NEAR", "NIO", "PAB", "PEN", "PHP", "POL", "SAR", "SLE", "SOL", "SOS", "STN", "SUI",
        "TND", "TON", "TOP", "TRY", "UNI", "XAF", "XCD", "XOF", "XPF",
    ]

    /// Symbols that name exactly one currency. "kr", "R", "Fr" and "₨" are
    /// shared by several and stay out.
    private static let curatedSymbols: [String: String] = [
        "$": "USD", "A$": "AUD", "AU$": "AUD", "C$": "CAD", "CA$": "CAD", "CN¥": "CNY", "Ft": "HUF",
        "HK$": "HKD", "JP¥": "JPY", "Kč": "CZK", "MX$": "MXN", "NT$": "TWD", "NZ$": "NZD", "R$": "BRL",
        "RM": "MYR", "Rp": "IDR", "S$": "SGD", "US$": "USD", "zł": "PLN", "£": "GBP", "¥": "JPY",
        "Ξ": "ETH", "৳": "BDT", "฿": "THB", "៛": "KHR", "₡": "CRC", "₦": "NGN", "₩": "KRW", "₪": "ILS",
        "₫": "VND", "€": "EUR", "₭": "LAK", "₮": "MNT", "₱": "PHP", "₲": "PYG", "₴": "UAH", "₵": "GHS",
        "₸": "KZT", "₹": "INR", "₺": "TRY", "₼": "AZN", "₽": "RUB", "₾": "GEL", "₿": "BTC", "元": "CNY",
    ]

    /// Short names that point at one currency only.
    private static let curatedNames: [String: String] = [
        "baht": "THB", "boliviano": "BOB", "bolivianos": "BOB", "cedi": "GHS", "cedis": "GHS",
        "dollar": "USD", "dollars": "USD", "dong": "VND", "euro": "EUR", "euros": "EUR",
        "forint": "HUF", "forints": "HUF", "guarani": "PYG", "hryvnia": "UAH", "hryvnias": "UAH",
        "koruna": "CZK", "koruny": "CZK", "kyat": "MMK", "lari": "GEL", "lei": "RON", "leu": "RON",
        "lira": "TRY", "naira": "NGN", "pound sterling": "GBP", "pounds sterling": "GBP",
        "quetzal": "GTQ", "quetzales": "GTQ", "rand": "ZAR", "reais": "BRL", "renminbi": "CNY",
        "riel": "KHR", "ringgit": "MYR", "rmb": "CNY", "rouble": "RUB", "roubles": "RUB",
        "ruble": "RUB", "rubles": "RUB", "rupiah": "IDR", "shekel": "ILS", "shekels": "ILS",
        "sheqalim": "ILS", "sheqel": "ILS", "sterling": "GBP", "swiss franc": "CHF",
        "swiss francs": "CHF", "taka": "BDT", "tenge": "KZT", "tugrik": "MNT", "won": "KRW",
        "yen": "JPY", "yuan": "CNY", "zloty": "PLN", "zlotych": "PLN", "zlotys": "PLN", "złoty": "PLN",
    ]

    /// Words that are both a unit and a currency.
    private static let ambiguous: [String: String] = [
        "pound": "GBP", "pounds": "GBP",
    ]

    /// Every common ISO currency code.
    static var fiatCodes: [String] {
        Locale.commonISOCurrencyCodes.map { $0.uppercased() }
    }

    /// Builds the index for the Mac's language. Names that land on two
    /// currencies are dropped rather than guessed.
    static func makeIndex(locale: Locale) -> Index {
        var names: [String: String] = [:]
        var conflicted: Set<String> = []
        var symbols: [String: String] = curatedSymbols

        func add(_ rawName: String, _ code: String) {
            let name = rawName
                .folding(options: [.caseInsensitive], locale: locale)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2, !conflicted.contains(name) else { return }
            if let existing = names[name], existing != code {
                names[name] = nil
                conflicted.insert(name)
                return
            }
            names[name] = code
        }

        let english = Locale(identifier: "en_US")
        let languages = [english, locale]
        for code in fiatCodes {
            if wordLikeCodes.contains(code) {
                symbols[code] = code
            } else {
                add(code, code)
            }
            for language in languages {
                guard let name = language.localizedString(forCurrencyCode: code), name.uppercased() != code else { continue }
                add(name, code)
                if !name.hasSuffix("s") { add(name + "s", code) }
            }
        }
        for (code, cryptoNames) in crypto {
            if wordLikeCodes.contains(code) {
                symbols[code] = code
            } else {
                add(code, code)
            }
            for name in cryptoNames { add(name, code) }
        }
        for (name, code) in curatedNames { add(name, code) }
        // A curated name settles what generated names left ambiguous.
        for (name, code) in curatedNames where names[name] == nil {
            names[name] = code
        }
        for word in ambiguous.keys { names[word] = nil }

        let longest = max(
            names.keys.map(\.count).max() ?? 1,
            symbols.keys.map(\.count).max() ?? 1
        )
        return Index(names: names, symbols: symbols, ambiguousWithUnits: ambiguous, longest: longest)
    }

    /// The Mac's home currency.
    static func homeCurrency(for locale: Locale) -> String? {
        locale.currency?.identifier.uppercased()
    }
}

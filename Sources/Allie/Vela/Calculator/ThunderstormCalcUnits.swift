import DroppyKit
//
//  ThunderstormCalcUnits.swift
//  Droppy
//
//  The calculator's units. Every unit is a factor (and, for temperatures,
//  an offset) on a vector of base quantities, so a product or a quotient of
//  units is a unit too: km/h, kWh, mAh × V, m² and MB/s all fall out of the
//  same arithmetic. Units with a Foundation counterpart format through
//  Foundation, so their symbols follow the Mac's language.
//

import Foundation

/// The exponents of the base quantities a unit measures.
struct ThunderstormCalcDimension: Hashable, Sendable {
    var length = 0
    var mass = 0
    var time = 0
    var temperature = 0
    var current = 0
    /// Information, counted in bits.
    var data = 0
    var angle = 0

    static let none = ThunderstormCalcDimension()
    static let length = ThunderstormCalcDimension(length: 1)
    static let mass = ThunderstormCalcDimension(mass: 1)
    static let time = ThunderstormCalcDimension(time: 1)
    static let temperature = ThunderstormCalcDimension(temperature: 1)
    static let current = ThunderstormCalcDimension(current: 1)
    static let data = ThunderstormCalcDimension(data: 1)
    static let angle = ThunderstormCalcDimension(angle: 1)
    static let area = ThunderstormCalcDimension(length: 2)
    static let volume = ThunderstormCalcDimension(length: 3)
    static let speed = ThunderstormCalcDimension(length: 1, time: -1)
    static let frequency = ThunderstormCalcDimension(time: -1)
    static let force = ThunderstormCalcDimension(length: 1, mass: 1, time: -2)
    static let pressure = ThunderstormCalcDimension(length: -1, mass: 1, time: -2)
    static let energy = ThunderstormCalcDimension(length: 2, mass: 1, time: -2)
    static let power = ThunderstormCalcDimension(length: 2, mass: 1, time: -3)
    static let voltage = ThunderstormCalcDimension(length: 2, mass: 1, time: -3, current: -1)
    static let resistance = ThunderstormCalcDimension(length: 2, mass: 1, time: -3, current: -2)
    static let charge = ThunderstormCalcDimension(time: 1, current: 1)
    static let dataRate = ThunderstormCalcDimension(time: -1, data: 1)
    static let flow = ThunderstormCalcDimension(length: 3, time: -1)

    var isNone: Bool { self == .none }

    /// How far any exponent strays; a unit beyond a dozen is a typing slip.
    var isReasonable: Bool {
        [length, mass, time, temperature, current, data, angle].allSatisfy { abs($0) <= 12 }
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(
            length: lhs.length + rhs.length, mass: lhs.mass + rhs.mass, time: lhs.time + rhs.time,
            temperature: lhs.temperature + rhs.temperature, current: lhs.current + rhs.current,
            data: lhs.data + rhs.data, angle: lhs.angle + rhs.angle
        )
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        lhs + rhs.scaled(by: -1)
    }

    func scaled(by power: Int) -> Self {
        Self(
            length: length * power, mass: mass * power, time: time * power,
            temperature: temperature * power, current: current * power,
            data: data * power, angle: angle * power
        )
    }
}

/// One unit: what it measures, how big it is in base units, and how it is
/// written.
struct ThunderstormCalcUnit: Hashable, Sendable {
    let id: String
    let symbol: String
    let dimension: ThunderstormCalcDimension
    /// Base units per one of this unit (metres, kilograms, seconds, kelvin,
    /// amperes, bits, radians and their products).
    let factor: Double
    /// Temperatures only: kelvin = value × factor + offset.
    var offset: Double = 0

    var isTemperature: Bool { dimension == .temperature && (offset != 0 || id == "kelvin" || id == "rankine") }

    func toBase(_ value: Double) -> Double { value * factor + offset }
    func fromBase(_ value: Double) -> Double { (value - offset) / factor }

    /// The product of two units (m × m = m², kW × h = kW·h).
    static func product(_ lhs: Self, _ rhs: Self) -> Self {
        let symbol: String
        if lhs.symbol == rhs.symbol {
            symbol = Self.raising(lhs.symbol, to: 2)
        } else {
            symbol = "\(lhs.symbol)·\(rhs.symbol)"
        }
        return Self(
            id: "(\(lhs.id)*\(rhs.id))",
            symbol: symbol,
            dimension: lhs.dimension + rhs.dimension,
            factor: lhs.factor * rhs.factor
        )
    }

    /// The quotient of two units (km / h = km/h).
    static func quotient(_ lhs: Self, _ rhs: Self) -> Self {
        let right = rhs.symbol.contains("/") || rhs.symbol.contains("·") ? "(\(rhs.symbol))" : rhs.symbol
        return Self(
            id: "(\(lhs.id)/\(rhs.id))",
            symbol: "\(lhs.symbol)/\(right)",
            dimension: lhs.dimension - rhs.dimension,
            factor: lhs.factor / rhs.factor
        )
    }

    /// One over a unit (1 / s).
    static func reciprocal(_ unit: Self) -> Self {
        let symbol = unit.symbol.contains("/") || unit.symbol.contains("·") ? "(\(unit.symbol))" : unit.symbol
        return Self(
            id: "(1/\(unit.id))",
            symbol: "1/\(symbol)",
            dimension: ThunderstormCalcDimension.none - unit.dimension,
            factor: 1 / unit.factor
        )
    }

    /// A unit to a whole power (m^3 = m³).
    static func power(_ unit: Self, _ exponent: Int) -> Self {
        Self(
            id: "(\(unit.id)^\(exponent))",
            symbol: raising(unit.symbol, to: exponent),
            dimension: unit.dimension.scaled(by: exponent),
            factor: Foundation.pow(unit.factor, Double(exponent))
        )
    }

    private static func raising(_ symbol: String, to exponent: Int) -> String {
        let superscripts: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵",
            "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻",
        ]
        let digits = String(String(exponent).compactMap { superscripts[$0] })
        let base = symbol.contains("/") || symbol.contains("·") ? "(\(symbol))" : symbol
        return base + digits
    }
}

/// Every unit the calculator knows, by the names people type.
enum ThunderstormCalcUnits {
    struct Entry: Sendable {
        let unit: ThunderstormCalcUnit
        /// Matched without regard to case ("kilometers", "km").
        let names: [String]
        /// Matched exactly as written ("Mb" is megabits, "MB" megabytes).
        let symbols: [String]
    }

    private static func entry(
        _ id: String, _ symbol: String, _ dimension: ThunderstormCalcDimension, _ factor: Double,
        offset: Double = 0, names: [String] = [], symbols: [String] = []
    ) -> Entry {
        Entry(
            unit: ThunderstormCalcUnit(id: id, symbol: symbol, dimension: dimension, factor: factor, offset: offset),
            names: names,
            symbols: symbols
        )
    }

    /// A pixel at the CSS reference density; a query may name its own
    /// ("at 300 ppi").
    static let referencePixelsPerInch = 96.0
    /// What an em and a rem stand for, in pixels.
    static let pixelsPerEm = 16.0

    static let inch = 0.0254
    static let pound = 0.45359237
    static let usGallon = 3.785411784e-3
    static let ukGallon = 4.54609e-3

    // MARK: Catalog

    static let entries: [Entry] = {
        let groups: [[Entry]] = [
            length, mass, time, temperature, volume, area, speed, energy, power,
            electrical, force, pressure, frequency, data, dataRates, angle,
        ]
        return groups.flatMap { $0 }
    }()

    private static let length: [Entry] = [
        entry("nanometers", "nm", .length, 1e-9, names: ["nanometer", "nanometers", "nanometre", "nanometres", "nm"]),
        entry("micrometers", "µm", .length, 1e-6, names: ["micrometer", "micrometers", "micrometre", "micrometres", "micron", "microns", "µm", "μm", "um"]),
        entry("millimeters", "mm", .length, 1e-3, names: ["millimeter", "millimeters", "millimetre", "millimetres", "mm"]),
        entry("centimeters", "cm", .length, 1e-2, names: ["centimeter", "centimeters", "centimetre", "centimetres", "cm"]),
        entry("decimeters", "dm", .length, 0.1, names: ["decimeter", "decimeters", "decimetre", "decimetres", "dm"]),
        entry("meters", "m", .length, 1, names: ["meter", "meters", "metre", "metres", "m"]),
        entry("kilometers", "km", .length, 1000, names: ["kilometer", "kilometers", "kilometre", "kilometres", "km", "kms"]),
        entry("inches", "in", .length, inch, names: ["inch", "inches", "in", "\"", "″"]),
        entry("feet", "ft", .length, 0.3048, names: ["foot", "feet", "ft", "'", "′"]),
        entry("yards", "yd", .length, 0.9144, names: ["yard", "yards", "yd", "yds"]),
        entry("miles", "mi", .length, 1609.344, names: ["mile", "miles", "mi"]),
        entry("nauticalMiles", "nmi", .length, 1852, names: ["nautical mile", "nautical miles", "nmi"], symbols: ["NM"]),
        // Type and screens: a point is 1/72 inch; a pixel, an em and a rem
        // follow the pixel density (`pixel` below).
        entry("points", "pt", .length, inch / 72, names: ["pt", "pts", "typographic point", "typographic points"]),
        entry("lightYears", "ly", .length, 9.4607304725808e15, names: ["light year", "light years", "light-year", "light-years", "ly"]),
        entry("astronomicalUnits", "au", .length, 1.495978707e11, names: ["astronomical unit", "astronomical units"], symbols: ["AU", "au"]),
    ]

    /// The screen units, whose size depends on the pixel density.
    static let pixelUnits: [(id: String, symbol: String, pixels: Double, names: [String])] = [
        ("pixels", "px", 1, ["pixel", "pixels", "px"]),
        ("ems", "em", pixelsPerEm, ["em", "ems"]),
        ("rems", "rem", pixelsPerEm, ["rem", "rems"]),
    ]

    static func pixelUnit(id: String, symbol: String, pixels: Double, pixelsPerInch: Double) -> ThunderstormCalcUnit {
        ThunderstormCalcUnit(id: id, symbol: symbol, dimension: .length, factor: pixels * inch / pixelsPerInch)
    }

    private static let mass: [Entry] = [
        entry("micrograms", "µg", .mass, 1e-9, names: ["microgram", "micrograms", "mcg", "µg", "μg", "ug"]),
        entry("milligrams", "mg", .mass, 1e-6, names: ["milligram", "milligrams", "mg"]),
        entry("grams", "g", .mass, 1e-3, names: ["gram", "grams", "gramme", "grammes", "g", "gr"]),
        entry("kilograms", "kg", .mass, 1, names: ["kilogram", "kilograms", "kilogramme", "kilogrammes", "kilo", "kilos", "kg", "kgs"]),
        entry("metricTons", "t", .mass, 1000, names: ["tonne", "tonnes", "metric ton", "metric tons", "t"]),
        entry("ounces", "oz", .mass, pound / 16, names: ["ounce", "ounces", "oz"]),
        entry("pounds", "lb", .mass, pound, names: ["pound", "pounds", "lb", "lbs"]),
        entry("stones", "st", .mass, pound * 14, names: ["stone", "stones", "st"]),
        entry("shortTons", "ton", .mass, pound * 2000, names: ["short ton", "short tons", "us ton", "us tons"]),
        entry("longTons", "long ton", .mass, pound * 2240, names: ["long ton", "long tons", "imperial ton", "imperial tons", "uk ton", "uk tons"]),
        entry("carats", "ct", .mass, 2e-4, names: ["carat", "carats"]),
    ]

    /// "ton" is a short ton in the United States and a tonne elsewhere.
    static func tonUnit(for locale: Locale) -> ThunderstormCalcUnit {
        let id = locale.region?.identifier == "US" ? "shortTons" : "metricTons"
        return unit(id: id)!
    }

    private static let time: [Entry] = [
        entry("nanoseconds", "ns", .time, 1e-9, names: ["nanosecond", "nanoseconds", "ns"]),
        entry("microseconds", "µs", .time, 1e-6, names: ["microsecond", "microseconds", "µs", "μs"]),
        entry("milliseconds", "ms", .time, 1e-3, names: ["millisecond", "milliseconds", "ms", "msec"]),
        entry("seconds", "s", .time, 1, names: ["second", "seconds", "sec", "secs", "s"]),
        entry("minutes", "min", .time, 60, names: ["minute", "minutes", "min", "mins"]),
        entry("hours", "h", .time, 3600, names: ["hour", "hours", "hr", "hrs", "h"]),
        entry("days", "d", .time, 86_400, names: ["day", "days", "d"]),
        entry("weeks", "wk", .time, 604_800, names: ["week", "weeks", "wk", "wks"]),
        // A Gregorian month and year on average: 365.2425 days a year.
        entry("months", "mo", .time, 2_629_746, names: ["month", "months", "mo", "mos"]),
        entry("years", "yr", .time, 31_556_952, names: ["year", "years", "yr", "yrs"]),
        entry("decades", "decades", .time, 315_569_520, names: ["decade", "decades"]),
        entry("centuries", "centuries", .time, 3_155_695_200, names: ["century", "centuries"]),
    ]

    private static let temperature: [Entry] = [
        entry("celsius", "°C", .temperature, 1, offset: 273.15, names: ["celsius", "centigrade", "°c", "º c", "°c", "degc", "degrees celsius", "degree celsius", "c"]),
        entry("fahrenheit", "°F", .temperature, 5.0 / 9.0, offset: 459.67 * 5.0 / 9.0, names: ["fahrenheit", "°f", "degf", "degrees fahrenheit", "degree fahrenheit", "f"]),
        entry("kelvin", "K", .temperature, 1, names: ["kelvin", "kelvins", "°k"], symbols: ["K"]),
    ]

    private static let volume: [Entry] = [
        entry("milliliters", "mL", .volume, 1e-6, names: ["milliliter", "milliliters", "millilitre", "millilitres", "ml"]),
        entry("centiliters", "cL", .volume, 1e-5, names: ["centiliter", "centiliters", "centilitre", "centilitres", "cl"]),
        entry("deciliters", "dL", .volume, 1e-4, names: ["deciliter", "deciliters", "decilitre", "decilitres", "dl"]),
        entry("liters", "L", .volume, 1e-3, names: ["liter", "liters", "litre", "litres", "l", "ltr"]),
        entry("cubicCentimeters", "cm³", .volume, 1e-6, names: ["cc", "cubic centimeter", "cubic centimeters", "cubic centimetre", "cubic centimetres"]),
        entry("cubicMeters", "m³", .volume, 1, names: ["cubic meter", "cubic meters", "cubic metre", "cubic metres"]),
        entry("cubicFeet", "ft³", .volume, 0.028316846592, names: ["cubic foot", "cubic feet", "cu ft"]),
        entry("cubicInches", "in³", .volume, 1.6387064e-5, names: ["cubic inch", "cubic inches", "cu in"]),
        entry("gallons", "gal", .volume, usGallon, names: ["us gallon", "us gallons", "us gal"]),
        entry("imperialGallons", "gal (UK)", .volume, ukGallon, names: ["uk gallon", "uk gallons", "imperial gallon", "imperial gallons", "uk gal", "imp gal"]),
        entry("quarts", "qt", .volume, usGallon / 4, names: ["quart", "quarts", "qt", "us quart", "us quarts"]),
        entry("imperialQuarts", "qt (UK)", .volume, ukGallon / 4, names: ["uk quart", "uk quarts", "imperial quart", "imperial quarts"]),
        entry("pints", "pint", .volume, usGallon / 8, names: ["us pint", "us pints"]),
        entry("imperialPints", "pint (UK)", .volume, ukGallon / 8, names: ["uk pint", "uk pints", "imperial pint", "imperial pints"]),
        entry("cups", "cup", .volume, usGallon / 16, names: ["cup", "cups", "us cup", "us cups"]),
        entry("metricCups", "cup (metric)", .volume, 2.5e-4, names: ["metric cup", "metric cups"]),
        entry("tablespoons", "tbsp", .volume, usGallon / 256, names: ["tablespoon", "tablespoons", "tbsp", "tbs", "tbl"]),
        entry("teaspoons", "tsp", .volume, usGallon / 768, names: ["teaspoon", "teaspoons", "tsp"]),
        entry("fluidOunces", "fl oz", .volume, usGallon / 128, names: ["fluid ounce", "fluid ounces", "fl oz", "fl. oz", "fl.oz", "floz", "us fl oz"]),
        entry("imperialFluidOunces", "fl oz (UK)", .volume, ukGallon / 160, names: ["uk fl oz", "imperial fluid ounce", "imperial fluid ounces", "uk fluid ounce", "uk fluid ounces"]),
    ]

    /// "gallon" and "pint" are the imperial ones in the United Kingdom.
    static func gallonUnit(for locale: Locale) -> ThunderstormCalcUnit {
        unit(id: locale.region?.identifier == "GB" ? "imperialGallons" : "gallons")!
    }

    static func pintUnit(for locale: Locale) -> ThunderstormCalcUnit {
        unit(id: locale.region?.identifier == "GB" ? "imperialPints" : "pints")!
    }

    private static let area: [Entry] = [
        entry("hectares", "ha", .area, 10_000, names: ["hectare", "hectares", "ha"]),
        entry("acres", "ac", .area, 4046.8564224, names: ["acre", "acres", "ac"]),
        entry("ares", "a", .area, 100, names: ["are", "ares"]),
        entry("squareMeters", "m²", .area, 1, names: ["square meter", "square meters", "square metre", "square metres", "sq m", "sqm"]),
        entry("squareKilometers", "km²", .area, 1e6, names: ["square kilometer", "square kilometers", "square kilometre", "square kilometres", "sq km", "sqkm"]),
        entry("squareCentimeters", "cm²", .area, 1e-4, names: ["square centimeter", "square centimeters", "square centimetre", "square centimetres", "sq cm"]),
        entry("squareFeet", "ft²", .area, 0.09290304, names: ["square foot", "square feet", "sq ft", "sqft"]),
        entry("squareInches", "in²", .area, 6.4516e-4, names: ["square inch", "square inches", "sq in"]),
        entry("squareYards", "yd²", .area, 0.83612736, names: ["square yard", "square yards", "sq yd"]),
        entry("squareMiles", "mi²", .area, 2_589_988.110336, names: ["square mile", "square miles", "sq mi", "sqmi"]),
    ]

    private static let speed: [Entry] = [
        entry("kilometersPerHour", "km/h", .speed, 1000.0 / 3600.0, names: ["kilometers per hour", "kilometres per hour", "kph", "kmh", "kmph"]),
        entry("milesPerHour", "mph", .speed, 1609.344 / 3600.0, names: ["miles per hour", "mph"]),
        entry("metersPerSecond", "m/s", .speed, 1, names: ["meters per second", "metres per second", "mps"]),
        entry("knots", "kn", .speed, 1852.0 / 3600.0, names: ["knot", "knots", "kn", "kt", "kts"]),
        entry("feetPerSecond", "ft/s", .speed, 0.3048, names: ["feet per second", "fps"]),
        entry("mach", "Mach", .speed, 343, names: ["mach"]),
    ]

    private static let energy: [Entry] = [
        entry("joules", "J", .energy, 1, names: ["joule", "joules"], symbols: ["J"]),
        entry("kilojoules", "kJ", .energy, 1e3, names: ["kilojoule", "kilojoules", "kj"]),
        entry("megajoules", "MJ", .energy, 1e6, names: ["megajoule", "megajoules"], symbols: ["MJ"]),
        entry("calories", "cal", .energy, 4.184, names: ["cal", "small calorie", "small calories"]),
        // Food calories are kilocalories, which is what "calories" means on
        // a label.
        entry("kilocalories", "kcal", .energy, 4184, names: ["kilocalorie", "kilocalories", "kcal", "calorie", "calories"], symbols: ["Cal"]),
        entry("wattHours", "Wh", .energy, 3600, names: ["watt hour", "watt hours", "watt-hour", "watt-hours", "wh"]),
        entry("milliwattHours", "mWh", .energy, 3.6, names: ["milliwatt hour", "milliwatt hours"], symbols: ["mWh"]),
        entry("kilowattHours", "kWh", .energy, 3.6e6, names: ["kilowatt hour", "kilowatt hours", "kilowatt-hour", "kilowatt-hours", "kwh"]),
        entry("megawattHours", "MWh", .energy, 3.6e9, names: ["megawatt hour", "megawatt hours"], symbols: ["MWh"]),
        entry("btu", "BTU", .energy, 1055.05585262, names: ["btu", "btus", "british thermal unit", "british thermal units"]),
        entry("electronvolts", "eV", .energy, 1.602176634e-19, names: ["electronvolt", "electronvolts", "electron volt", "electron volts", "ev"]),
    ]

    private static let power: [Entry] = [
        entry("milliwatts", "mW", .power, 1e-3, names: ["milliwatt", "milliwatts"], symbols: ["mW"]),
        entry("watts", "W", .power, 1, names: ["watt", "watts", "w"]),
        entry("kilowatts", "kW", .power, 1e3, names: ["kilowatt", "kilowatts", "kw"]),
        entry("megawatts", "MW", .power, 1e6, names: ["megawatt", "megawatts"], symbols: ["MW"]),
        entry("gigawatts", "GW", .power, 1e9, names: ["gigawatt", "gigawatts", "gw"]),
        entry("horsepower", "hp", .power, 745.69987158227022, names: ["horsepower", "hp", "bhp"]),
    ]

    private static let electrical: [Entry] = [
        entry("millivolts", "mV", .voltage, 1e-3, names: ["millivolt", "millivolts"], symbols: ["mV"]),
        entry("volts", "V", .voltage, 1, names: ["volt", "volts", "v"]),
        entry("kilovolts", "kV", .voltage, 1e3, names: ["kilovolt", "kilovolts", "kv"]),
        entry("milliamperes", "mA", .current, 1e-3, names: ["milliamp", "milliamps", "milliampere", "milliamperes"], symbols: ["mA"]),
        entry("amperes", "A", .current, 1, names: ["amp", "amps", "ampere", "amperes"], symbols: ["A"]),
        entry("ohms", "Ω", .resistance, 1, names: ["ohm", "ohms", "Ω", "ω"]),
        entry("kiloohms", "kΩ", .resistance, 1e3, names: ["kiloohm", "kiloohms", "kilohm", "kilohms", "kohm", "kohms", "kΩ"]),
        entry("megaohms", "MΩ", .resistance, 1e6, names: ["megaohm", "megaohms", "megohm", "megohms", "mohm"], symbols: ["MΩ"]),
        entry("milliampHours", "mAh", .charge, 3.6, names: ["milliamp hour", "milliamp hours", "milliampere hour", "milliampere hours", "mah"]),
        entry("ampHours", "Ah", .charge, 3600, names: ["amp hour", "amp hours", "ampere hour", "ampere hours", "ah"]),
        entry("coulombs", "C", .charge, 1, names: ["coulomb", "coulombs"]),
    ]

    private static let force: [Entry] = [
        entry("newtons", "N", .force, 1, names: ["newton", "newtons"], symbols: ["N"]),
        entry("kilonewtons", "kN", .force, 1e3, names: ["kilonewton", "kilonewtons"], symbols: ["kN"]),
        entry("poundsForce", "lbf", .force, pound * 9.80665, names: ["pound-force", "pounds-force", "pound force", "pounds force", "lbf"]),
        entry("kilogramsForce", "kgf", .force, 9.80665, names: ["kilogram-force", "kilograms-force", "kgf"]),
    ]

    private static let pressure: [Entry] = [
        entry("pascals", "Pa", .pressure, 1, names: ["pascal", "pascals", "pa"]),
        entry("hectopascals", "hPa", .pressure, 100, names: ["hectopascal", "hectopascals", "hpa"]),
        entry("kilopascals", "kPa", .pressure, 1e3, names: ["kilopascal", "kilopascals", "kpa"]),
        entry("megapascals", "MPa", .pressure, 1e6, names: ["megapascal", "megapascals", "mpa"]),
        entry("bars", "bar", .pressure, 1e5, names: ["bar", "bars"]),
        entry("millibars", "mbar", .pressure, 100, names: ["millibar", "millibars", "mbar"]),
        entry("psi", "psi", .pressure, 6894.757293168, names: ["psi", "pounds per square inch"]),
        entry("atmospheres", "atm", .pressure, 101_325, names: ["atmosphere", "atmospheres", "atm"]),
        entry("millimetersOfMercury", "mmHg", .pressure, 133.322387415, names: ["mmhg", "millimeters of mercury", "millimetres of mercury", "torr"]),
        entry("inchesOfMercury", "inHg", .pressure, 3386.389, names: ["inhg", "inches of mercury"]),
    ]

    private static let frequency: [Entry] = [
        entry("hertz", "Hz", .frequency, 1, names: ["hertz", "hz"]),
        entry("kilohertz", "kHz", .frequency, 1e3, names: ["kilohertz", "khz"]),
        entry("megahertz", "MHz", .frequency, 1e6, names: ["megahertz", "mhz"]),
        entry("gigahertz", "GHz", .frequency, 1e9, names: ["gigahertz", "ghz"]),
        entry("rpm", "rpm", .frequency, 1.0 / 60.0, names: ["rpm", "revolutions per minute"]),
    ]

    // Data: a lowercase b is a bit and an uppercase B a byte ("Mb" and
    // "MB"), except "kb", "mb", "gb" and "tb" typed all in lowercase, which
    // people mean as bytes. Decimal prefixes are powers of 1000 (as macOS
    // counts), binary ones (KiB) powers of 1024.
    private static let data: [Entry] = [
        entry("bits", "bit", .data, 1, names: ["bit", "bits"], symbols: ["b"]),
        entry("bytes", "B", .data, 8, names: ["byte", "bytes"], symbols: ["B"]),
        entry("kilobits", "kbit", .data, 1e3, names: ["kilobit", "kilobits", "kbit", "kbits"], symbols: ["Kb"]),
        entry("megabits", "Mbit", .data, 1e6, names: ["megabit", "megabits", "mbit", "mbits"], symbols: ["Mb"]),
        entry("gigabits", "Gbit", .data, 1e9, names: ["gigabit", "gigabits", "gbit", "gbits"], symbols: ["Gb"]),
        entry("terabits", "Tbit", .data, 1e12, names: ["terabit", "terabits", "tbit", "tbits"], symbols: ["Tb"]),
        entry("kilobytes", "kB", .data, 8e3, names: ["kilobyte", "kilobytes", "kb", "kbyte", "kbytes"], symbols: ["kB", "KB"]),
        entry("megabytes", "MB", .data, 8e6, names: ["megabyte", "megabytes", "mb", "mbyte", "mbytes"], symbols: ["MB"]),
        entry("gigabytes", "GB", .data, 8e9, names: ["gigabyte", "gigabytes", "gb", "gbyte", "gbytes", "gig", "gigs"], symbols: ["GB"]),
        entry("terabytes", "TB", .data, 8e12, names: ["terabyte", "terabytes", "tb"], symbols: ["TB"]),
        entry("petabytes", "PB", .data, 8e15, names: ["petabyte", "petabytes", "pb"], symbols: ["PB"]),
        entry("kibibytes", "KiB", .data, 8 * 1024, names: ["kibibyte", "kibibytes", "kib"]),
        entry("mebibytes", "MiB", .data, 8 * 1_048_576, names: ["mebibyte", "mebibytes", "mib"]),
        entry("gibibytes", "GiB", .data, 8 * 1_073_741_824, names: ["gibibyte", "gibibytes", "gib"]),
        entry("tebibytes", "TiB", .data, 8 * 1_099_511_627_776, names: ["tebibyte", "tebibytes", "tib"]),
        entry("pebibytes", "PiB", .data, 8 * 1_125_899_906_842_624, names: ["pebibyte", "pebibytes", "pib"]),
    ]

    private static let dataRates: [Entry] = [
        entry("bitsPerSecond", "bit/s", .dataRate, 1, names: ["bps", "bits per second", "bit per second"]),
        entry("kilobitsPerSecond", "kbit/s", .dataRate, 1e3, names: ["kbps", "kilobits per second", "kbit/s"]),
        entry("megabitsPerSecond", "Mbit/s", .dataRate, 1e6, names: ["mbps", "megabits per second", "mbit/s"]),
        entry("gigabitsPerSecond", "Gbit/s", .dataRate, 1e9, names: ["gbps", "gigabits per second", "gbit/s"]),
        entry("bytesPerSecond", "B/s", .dataRate, 8, names: ["bytes per second"], symbols: ["Bps"]),
        entry("kilobytesPerSecond", "kB/s", .dataRate, 8e3, names: ["kilobytes per second"], symbols: ["kBps", "KBps"]),
        entry("megabytesPerSecond", "MB/s", .dataRate, 8e6, names: ["megabytes per second"], symbols: ["MBps"]),
        entry("gigabytesPerSecond", "GB/s", .dataRate, 8e9, names: ["gigabytes per second"], symbols: ["GBps"]),
    ]

    private static let angle: [Entry] = [
        entry("radians", "rad", .angle, 1, names: ["radian", "radians", "rad", "rads"]),
        entry("degrees", "°", .angle, Double.pi / 180, names: ["degree", "degrees", "deg", "°", "º"]),
        entry("gradians", "grad", .angle, Double.pi / 200, names: ["gradian", "gradians", "gon", "grad"]),
        entry("turns", "turn", .angle, 2 * Double.pi, names: ["turn", "turns", "revolution", "revolutions"]),
        entry("arcminutes", "′", .angle, Double.pi / 10_800, names: ["arcminute", "arcminutes", "arcmin"]),
        entry("arcseconds", "″", .angle, Double.pi / 648_000, names: ["arcsecond", "arcseconds", "arcsec"]),
    ]

    // MARK: Lookup

    private static let byID: [String: ThunderstormCalcUnit] = {
        var map: [String: ThunderstormCalcUnit] = [:]
        for entry in entries { map[entry.unit.id] = entry.unit }
        return map
    }()

    static func unit(id: String) -> ThunderstormCalcUnit? {
        byID[id]
    }

    /// Lowercased name → unit ids, and exact symbol → unit id.
    struct Index: Sendable {
        let names: [String: String]
        let symbols: [String: String]
        let longestName: Int
    }

    static let index: Index = {
        var names: [String: String] = [:]
        var symbols: [String: String] = [:]
        for entry in entries {
            for name in entry.names {
                let key = name.lowercased()
                if names[key] == nil { names[key] = entry.unit.id }
            }
            for symbol in entry.symbols where symbols[symbol] == nil {
                symbols[symbol] = entry.unit.id
            }
        }
        // Words the locale decides ("ton", "gallon", "pint"), and the
        // screen units, which the pixel density decides.
        for word in ["ton", "tons", "gallon", "gallons", "gal", "pint", "pints"] {
            names[word] = "@" + word
        }
        for pixel in pixelUnits {
            for name in pixel.names { names[name] = "@" + pixel.id }
        }
        let longest = names.keys.map(\.count).max() ?? 1
        return Index(names: names, symbols: symbols, longestName: longest)
    }()

    // MARK: Foundation formatting

    /// The Foundation unit for a catalog unit, when Foundation has one, so
    /// its symbol is written the way the Mac's language writes it.
    static func foundationUnit(forID id: String) -> Dimension? {
        switch id {
        case "nanometers": return UnitLength.nanometers
        case "micrometers": return UnitLength.micrometers
        case "millimeters": return UnitLength.millimeters
        case "centimeters": return UnitLength.centimeters
        case "decimeters": return UnitLength.decimeters
        case "meters": return UnitLength.meters
        case "kilometers": return UnitLength.kilometers
        case "inches": return UnitLength.inches
        case "feet": return UnitLength.feet
        case "yards": return UnitLength.yards
        case "miles": return UnitLength.miles
        case "nauticalMiles": return UnitLength.nauticalMiles
        case "lightYears": return UnitLength.lightyears
        case "astronomicalUnits": return UnitLength.astronomicalUnits
        case "micrograms": return UnitMass.micrograms
        case "milligrams": return UnitMass.milligrams
        case "grams": return UnitMass.grams
        case "kilograms": return UnitMass.kilograms
        case "metricTons": return UnitMass.metricTons
        case "ounces": return UnitMass.ounces
        case "pounds": return UnitMass.pounds
        case "stones": return UnitMass.stones
        case "shortTons": return UnitMass.shortTons
        case "carats": return UnitMass.carats
        case "nanoseconds": return UnitDuration.nanoseconds
        case "microseconds": return UnitDuration.microseconds
        case "milliseconds": return UnitDuration.milliseconds
        case "seconds": return UnitDuration.seconds
        case "minutes": return UnitDuration.minutes
        case "hours": return UnitDuration.hours
        case "celsius": return UnitTemperature.celsius
        case "fahrenheit": return UnitTemperature.fahrenheit
        case "kelvin": return UnitTemperature.kelvin
        case "milliliters": return UnitVolume.milliliters
        case "centiliters": return UnitVolume.centiliters
        case "deciliters": return UnitVolume.deciliters
        case "liters": return UnitVolume.liters
        case "cubicCentimeters": return UnitVolume.cubicCentimeters
        case "cubicMeters": return UnitVolume.cubicMeters
        case "cubicFeet": return UnitVolume.cubicFeet
        case "cubicInches": return UnitVolume.cubicInches
        case "gallons": return UnitVolume.gallons
        case "quarts": return UnitVolume.quarts
        case "pints": return UnitVolume.pints
        case "cups": return UnitVolume.cups
        case "metricCups": return UnitVolume.metricCups
        case "tablespoons": return UnitVolume.tablespoons
        case "teaspoons": return UnitVolume.teaspoons
        case "fluidOunces": return UnitVolume.fluidOunces
        case "hectares": return UnitArea.hectares
        case "acres": return UnitArea.acres
        case "ares": return UnitArea.ares
        case "squareMeters": return UnitArea.squareMeters
        case "squareKilometers": return UnitArea.squareKilometers
        case "squareCentimeters": return UnitArea.squareCentimeters
        case "squareFeet": return UnitArea.squareFeet
        case "squareInches": return UnitArea.squareInches
        case "squareYards": return UnitArea.squareYards
        case "squareMiles": return UnitArea.squareMiles
        case "kilometersPerHour": return UnitSpeed.kilometersPerHour
        case "milesPerHour": return UnitSpeed.milesPerHour
        case "metersPerSecond": return UnitSpeed.metersPerSecond
        case "knots": return UnitSpeed.knots
        case "joules": return UnitEnergy.joules
        case "kilojoules": return UnitEnergy.kilojoules
        case "calories": return UnitEnergy.calories
        case "kilocalories": return UnitEnergy.kilocalories
        case "kilowattHours": return UnitEnergy.kilowattHours
        case "milliwatts": return UnitPower.milliwatts
        case "watts": return UnitPower.watts
        case "kilowatts": return UnitPower.kilowatts
        case "megawatts": return UnitPower.megawatts
        case "gigawatts": return UnitPower.gigawatts
        case "horsepower": return UnitPower.horsepower
        case "millivolts": return UnitElectricPotentialDifference.millivolts
        case "volts": return UnitElectricPotentialDifference.volts
        case "kilovolts": return UnitElectricPotentialDifference.kilovolts
        case "milliamperes": return UnitElectricCurrent.milliamperes
        case "amperes": return UnitElectricCurrent.amperes
        case "ohms": return UnitElectricResistance.ohms
        case "kiloohms": return UnitElectricResistance.kiloohms
        case "megaohms": return UnitElectricResistance.megaohms
        case "milliampHours": return UnitElectricCharge.milliampereHours
        case "ampHours": return UnitElectricCharge.ampereHours
        case "coulombs": return UnitElectricCharge.coulombs
        case "hectopascals": return UnitPressure.hectopascals
        case "kilopascals": return UnitPressure.kilopascals
        case "megapascals": return UnitPressure.megapascals
        case "bars": return UnitPressure.bars
        case "millibars": return UnitPressure.millibars
        case "psi": return UnitPressure.poundsForcePerSquareInch
        case "millimetersOfMercury": return UnitPressure.millimetersOfMercury
        case "inchesOfMercury": return UnitPressure.inchesOfMercury
        case "hertz": return UnitFrequency.hertz
        case "kilohertz": return UnitFrequency.kilohertz
        case "megahertz": return UnitFrequency.megahertz
        case "gigahertz": return UnitFrequency.gigahertz
        case "bits": return UnitInformationStorage.bits
        case "bytes": return UnitInformationStorage.bytes
        case "kilobits": return UnitInformationStorage.kilobits
        case "megabits": return UnitInformationStorage.megabits
        case "gigabits": return UnitInformationStorage.gigabits
        case "terabits": return UnitInformationStorage.terabits
        case "kilobytes": return UnitInformationStorage.kilobytes
        case "megabytes": return UnitInformationStorage.megabytes
        case "gigabytes": return UnitInformationStorage.gigabytes
        case "terabytes": return UnitInformationStorage.terabytes
        case "petabytes": return UnitInformationStorage.petabytes
        case "kibibytes": return UnitInformationStorage.kibibytes
        case "mebibytes": return UnitInformationStorage.mebibytes
        case "gibibytes": return UnitInformationStorage.gibibytes
        case "tebibytes": return UnitInformationStorage.tebibytes
        case "pebibytes": return UnitInformationStorage.pebibytes
        case "radians": return UnitAngle.radians
        case "degrees": return UnitAngle.degrees
        case "gradians": return UnitAngle.gradians
        case "turns": return UnitAngle.revolutions
        case "arcminutes": return UnitAngle.arcMinutes
        case "arcseconds": return UnitAngle.arcSeconds
        default: return nil
        }
    }

    /// The unit names the Mac's language uses for Foundation's units
    /// ("Kilometer", "キロメートル"), so they can be typed too.
    static func localizedNames(for locale: Locale) -> [String: String] {
        guard locale.language.languageCode?.identifier != "en" else { return [:] }
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        var names: [String: String] = [:]
        for entry in entries {
            guard let foundation = foundationUnit(forID: entry.unit.id) else { continue }
            for style in [Formatter.UnitStyle.long, .medium] {
                formatter.unitStyle = style
                let name = formatter.string(from: foundation)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                guard name.count >= 2, name.count <= 32, names[name] == nil else { continue }
                names[name] = entry.unit.id
            }
        }
        return names
    }
}

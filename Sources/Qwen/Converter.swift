import Foundation

/// Unit conversions and time zones answered on the phone, exactly and instantly, like the calculator:
/// "5 miles in km", "350F to C", "2 cups in ml", "what time is it in Tokyo", "3pm LA in London".
enum Converter {
    static func answer(_ text: String) -> String? {
        let lower = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))
        return units(lower) ?? timeAt(lower) ?? timeBetween(lower)
    }

    // MARK: Units

    private enum Kind { case length, mass, temperature, volume, speed }

    private static let unitNames: [(names: [String], unit: Dimension, kind: Kind, label: String)] = [
        (["mi", "mile", "miles"], UnitLength.miles, .length, "mi"),
        (["km", "kms", "kilometer", "kilometers", "kilometre", "kilometres"], UnitLength.kilometers, .length, "km"),
        (["m", "meter", "meters", "metre", "metres"], UnitLength.meters, .length, "m"),
        (["cm", "centimeter", "centimeters", "centimetre", "centimetres"], UnitLength.centimeters, .length, "cm"),
        (["mm", "millimeter", "millimeters", "millimetre", "millimetres"], UnitLength.millimeters, .length, "mm"),
        (["ft", "foot", "feet", "'"], UnitLength.feet, .length, "ft"),
        (["inch", "inches", "\""], UnitLength.inches, .length, "in"),
        (["yd", "yard", "yards"], UnitLength.yards, .length, "yd"),
        (["lb", "lbs", "pound", "pounds"], UnitMass.pounds, .mass, "lb"),
        (["kg", "kgs", "kilo", "kilos", "kilogram", "kilograms"], UnitMass.kilograms, .mass, "kg"),
        (["g", "gram", "grams"], UnitMass.grams, .mass, "g"),
        (["oz", "ounce", "ounces"], UnitMass.ounces, .mass, "oz"),
        (["stone", "stones", "st"], UnitMass.stones, .mass, "st"),
        (["f", "°f", "fahrenheit", "degrees f", "degrees fahrenheit", "deg f"], UnitTemperature.fahrenheit, .temperature, "°F"),
        (["c", "°c", "celsius", "degrees c", "degrees celsius", "deg c", "centigrade"], UnitTemperature.celsius, .temperature, "°C"),
        (["k", "kelvin"], UnitTemperature.kelvin, .temperature, "K"),
        (["cup", "cups"], UnitVolume.cups, .volume, "cups"),
        (["ml", "milliliter", "milliliters", "millilitre", "millilitres"], UnitVolume.milliliters, .volume, "ml"),
        (["l", "liter", "liters", "litre", "litres"], UnitVolume.liters, .volume, "L"),
        (["gal", "gallon", "gallons"], UnitVolume.gallons, .volume, "gal"),
        (["qt", "quart", "quarts"], UnitVolume.quarts, .volume, "qt"),
        (["pt", "pint", "pints"], UnitVolume.pints, .volume, "pt"),
        (["tbsp", "tablespoon", "tablespoons"], UnitVolume.tablespoons, .volume, "tbsp"),
        (["tsp", "teaspoon", "teaspoons"], UnitVolume.teaspoons, .volume, "tsp"),
        (["fl oz", "floz", "fluid ounce", "fluid ounces"], UnitVolume.fluidOunces, .volume, "fl oz"),
        (["mph", "miles per hour"], UnitSpeed.milesPerHour, .speed, "mph"),
        (["kph", "kmh", "km/h", "kilometers per hour", "kilometres per hour"], UnitSpeed.kilometersPerHour, .speed, "km/h"),
        (["m/s", "meters per second", "metres per second"], UnitSpeed.metersPerSecond, .speed, "m/s"),
    ]

    private static func unit(_ name: String) -> (unit: Dimension, kind: Kind, label: String)? {
        let key = name.trimmingCharacters(in: .whitespaces)
        guard let entry = unitNames.first(where: { $0.names.contains(key) }) else { return nil }
        return (entry.unit, entry.kind, entry.label)
    }

    private static func units(_ lower: String) -> String? {
        let pattern = #"^(?:convert |what(?:'s| is) |how many (?:[a-z /°]+ )?is )?(-?[\d,]*\.?\d+)\s*([a-z°'"/ ]+?)\s+(?:in|to|into|as)\s+([a-z°'"/ ]+?)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let numberRange = Range(match.range(at: 1), in: lower),
              let fromRange = Range(match.range(at: 2), in: lower),
              let toRange = Range(match.range(at: 3), in: lower),
              let value = Double(lower[numberRange].replacingOccurrences(of: ",", with: "")),
              let from = unit(String(lower[fromRange])),
              let to = unit(String(lower[toRange])),
              from.kind == to.kind
        else { return nil }
        let result = Measurement(value: value, unit: from.unit).converted(to: to.unit).value
        return "\(format(value)) \(from.label) = **\(format(result)) \(to.label)**"
    }

    private static func format(_ value: Double) -> String {
        let digits = abs(value) >= 100 ? 1 : 2
        return value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    // MARK: Time zones

    private static let places: [String: (zone: String, name: String)] = {
        var map: [String: (String, String)] = [:]
        func add(_ keys: [String], _ zone: String, _ name: String) { for key in keys { map[key] = (zone, name) } }
        add(["la", "los angeles", "pst", "pdt", "pacific", "california", "seattle", "san francisco", "sf",
             "las vegas", "vegas", "portland", "san diego", "here"], "America/Los_Angeles", "Los Angeles")
        add(["ny", "nyc", "new york", "est", "edt", "eastern", "philadelphia", "philly", "boston", "miami",
             "atlanta", "dc", "washington dc", "detroit", "toronto"], "America/New_York", "New York")
        add(["chicago", "cst", "cdt", "central", "dallas", "houston", "austin", "nashville", "new orleans",
             "minneapolis"], "America/Chicago", "Chicago")
        add(["denver", "mst", "mdt", "mountain", "salt lake city"], "America/Denver", "Denver")
        add(["phoenix", "arizona"], "America/Phoenix", "Phoenix")
        add(["hawaii", "honolulu"], "Pacific/Honolulu", "Honolulu")
        add(["alaska", "anchorage"], "America/Anchorage", "Anchorage")
        add(["london", "uk", "england", "gmt", "bst"], "Europe/London", "London")
        add(["paris", "france", "cet"], "Europe/Paris", "Paris")
        add(["berlin", "germany"], "Europe/Berlin", "Berlin")
        add(["madrid", "spain"], "Europe/Madrid", "Madrid")
        add(["rome", "italy"], "Europe/Rome", "Rome")
        add(["amsterdam", "netherlands"], "Europe/Amsterdam", "Amsterdam")
        add(["lagos", "nigeria", "abuja"], "Africa/Lagos", "Lagos")
        add(["nairobi", "kenya"], "Africa/Nairobi", "Nairobi")
        add(["johannesburg", "south africa"], "Africa/Johannesburg", "Johannesburg")
        add(["cairo", "egypt"], "Africa/Cairo", "Cairo")
        add(["dubai", "uae"], "Asia/Dubai", "Dubai")
        add(["india", "mumbai", "delhi", "new delhi", "ist"], "Asia/Kolkata", "India")
        add(["singapore"], "Asia/Singapore", "Singapore")
        add(["hong kong"], "Asia/Hong_Kong", "Hong Kong")
        add(["china", "beijing", "shanghai"], "Asia/Shanghai", "China")
        add(["tokyo", "japan", "jst"], "Asia/Tokyo", "Tokyo")
        add(["seoul", "korea", "south korea"], "Asia/Seoul", "Seoul")
        add(["manila", "philippines"], "Asia/Manila", "Manila")
        add(["sydney", "australia"], "Australia/Sydney", "Sydney")
        add(["melbourne"], "Australia/Melbourne", "Melbourne")
        add(["auckland", "new zealand"], "Pacific/Auckland", "Auckland")
        add(["vancouver"], "America/Vancouver", "Vancouver")
        add(["mexico city", "mexico"], "America/Mexico_City", "Mexico City")
        add(["sao paulo", "brazil", "rio"], "America/Sao_Paulo", "São Paulo")
        add(["utc", "zulu"], "UTC", "UTC")
        return map.mapValues { (zone: $0.0, name: $0.1) }
    }()

    private static func zone(for place: String) -> (zone: TimeZone, name: String)? {
        let key = place.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+time$"#, with: "", options: .regularExpression)
        if let known = places[key], let zone = TimeZone(identifier: known.zone) { return (zone, known.name) }
        // Any city in the system's list: "lisbon" → Europe/Lisbon.
        let wanted = key.replacingOccurrences(of: " ", with: "_")
        if let id = TimeZone.knownTimeZoneIdentifiers.first(where: {
            $0.split(separator: "/").last?.lowercased() == wanted
        }), let zone = TimeZone(identifier: id) {
            return (zone, key.split(separator: " ").map { $0.capitalized }.joined(separator: " "))
        }
        return nil
    }

    /// "what time is it in Tokyo"
    private static func timeAt(_ lower: String) -> String? {
        guard let range = lower.range(of: #"^(?:what(?:'s| is) )?(?:the )?(?:current )?time(?: is it)?(?: right now)? in "#,
                                      options: .regularExpression),
              let place = zone(for: String(lower[range.upperBound...]))
        else { return nil }
        let formatter = DateFormatter()
        formatter.timeZone = place.zone
        formatter.dateFormat = "h:mm a"
        let time = formatter.string(from: Date())
        formatter.dateFormat = "EEEE"
        return "It's **\(time)** in \(place.name) (\(formatter.string(from: Date())))."
    }

    /// "3pm LA in London", "what's 9:30am est in pst"
    private static func timeBetween(_ lower: String) -> String? {
        let pattern = #"^(?:what(?:'s| is) )?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\s+(?:in\s+)?([a-z .]+?)\s+(?:in|to)\s+([a-z .]+?)(?: time)?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let hourRange = Range(match.range(at: 1), in: lower),
              let periodRange = Range(match.range(at: 3), in: lower),
              let fromRange = Range(match.range(at: 4), in: lower),
              let toRange = Range(match.range(at: 5), in: lower),
              var hour = Int(lower[hourRange]), (1...12).contains(hour),
              let from = zone(for: String(lower[fromRange])),
              let to = zone(for: String(lower[toRange]))
        else { return nil }
        let minute = Range(match.range(at: 2), in: lower).flatMap { Int(lower[$0]) } ?? 0
        let pm = lower[periodRange] == "pm"
        if hour == 12 { hour = 0 }
        if pm { hour += 12 }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = from.zone
        var parts = calendar.dateComponents([.year, .month, .day], from: Date())
        parts.hour = hour
        parts.minute = minute
        guard let date = calendar.date(from: parts) else { return nil }

        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.timeZone = from.zone
        let fromText = formatter.string(from: date)
        formatter.timeZone = to.zone
        let toText = formatter.string(from: date)

        var toCalendar = Calendar(identifier: .gregorian)
        toCalendar.timeZone = to.zone
        let dayShift = toCalendar.component(.day, from: date) - calendar.component(.day, from: date)
        let note = dayShift > 0 || dayShift < -20 ? " (next day)" : dayShift < 0 || dayShift > 20 ? " (day before)" : ""
        return "\(fromText) in \(from.name) = **\(toText) in \(to.name)**\(note)"
    }
}

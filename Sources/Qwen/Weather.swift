import Foundation

/// Weather straight from Open-Meteo (free, no key): today, tonight, tomorrow, a weekday, the
/// weekend or the week, for the city named in the question or the one in Memory. About a second,
/// no model involved. Fahrenheit and mph.
enum Weather {
    private static let triggers = [
        "weather", "forecast", "rain", "raining", "snow", "temperature", "how hot", "how cold", "umbrella",
        "sunny", "cloudy", "windy", "humid", "degrees outside", "jacket", "sunrise", "sunset", "uv",
        "uv index", "air quality", "aqi", "smog", "smoke",
    ]

    struct Ask: Sendable {
        let place: String?
        /// Days from today: 0 today, 1 tomorrow; several for "weekend" or "week".
        let days: [Int]
        let label: String
    }

    static func ask(in question: String) -> Ask? {
        let lower = question.lowercased()
        // Whole words only: "rain" must not match "brain" or "train".
        guard triggers.contains(where: { lower.range(of: #"\b\#($0)\b"#, options: .regularExpression) != nil })
        else { return nil }
        // "rain" in a song title or "snow" in a name is rare enough; skip obvious non-weather asks.
        for skip in ["song", "lyrics", "movie", "album", "recipe"] where lower.contains(skip) { return nil }

        var place: String?
        let pattern = #"(?i)\b(?:in|for|at|near)\s+([A-Za-z][A-Za-z .'\-]*(?:,\s*[A-Za-z .]+)?)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let matches = regex.matches(in: question, range: NSRange(question.startIndex..., in: question))
            for match in matches.reversed() {
                guard let range = Range(match.range(at: 1), in: question) else { continue }
                var candidate = String(question[range])
                // Cut off trailing time words: "in Chicago tomorrow" → "Chicago".
                for stop in [" today", " tonight", " tomorrow", " this", " next", " on ", " right now", " now",
                             " over", " during", " later"] {
                    if let cut = candidate.lowercased().range(of: stop) {
                        candidate = String(candidate[..<cut.lowerBound])
                    }
                }
                // "… and the next day", "… and Friday": the place ends at "and".
                if let cut = candidate.lowercased().range(of: " and ") { candidate = String(candidate[..<cut.lowerBound]) }
                candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                // "For tomorrow", "for the next day", "for Friday": a time, not a place.
                let lowered = candidate.lowercased()
                let timeStarts = ["today", "tonight", "tomorrow", "this ", "next ", "the next", "the day", "day after",
                                  "the following", "now", "later", "the rest", "sunday", "monday", "tuesday",
                                  "wednesday", "thursday", "friday", "saturday", "the weekend", "the week"]
                if lowered == "this" || lowered == "next" || timeStarts.contains(where: { lowered.hasPrefix($0) }) { continue }
                let words = ["the", "the morning", "the afternoon", "the evening", "the week", "the weekend",
                             "a", "my area", "here", "my city", "town", "night", "the night", "noon", "work",
                             "home", "school", "the moment", "general", "a bit", "an hour", "the day"]
                if !candidate.isEmpty, !words.contains(candidate.lowercased()) {
                    place = candidate
                    break
                }
            }
        }

        // When: one reading of time words for the whole app (TimeIntent). A forecast can't look
        // back, and late at night "tonight" still means the night under way.
        let intent = TimeIntent.read(question)
        let days = intent.days.map { max(0, $0) }.filter { $0 < 16 }
        var label = intent.label
        if intent.offset < 0 { label = lower.contains("tonight") ? "Tonight" : "Today" }
        if intent.offset >= 0, lower.contains("tonight") { label = "Tonight" }
        return Ask(place: place, days: days.isEmpty ? [0] : Array(Set(days)).sorted(), label: label)
    }

    struct Answer: Sendable {
        let text: String
        let source: SearchResult
    }

    /// The forecast, or a short note asking for a city. nil when the feeds can't be read.
    static func answer(_ ask: Ask) async -> Answer? {
        let source = SearchResult(title: "Open-Meteo forecast", url: "https://open-meteo.com", snippet: "", date: nil)
        guard let placeName = ask.place ?? (Memory.city.isEmpty ? nil : Memory.city) else {
            return Answer(
                text: "Which city? Ask \"weather in Chicago\", or say \"remember I live in Chicago\" once and I'll use it from then on.",
                source: source
            )
        }
        guard let spot = await locate(placeName) else {
            return Answer(text: "I couldn't find \"\(placeName)\". Try the city name, like \"Austin, TX\".", source: source)
        }

        struct Forecast: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double?
                let apparent_temperature: Double?
                let weather_code: Int?
                let wind_speed_10m: Double?
            }
            struct Daily: Decodable {
                let time: [String]?
                let weather_code: [Int?]?
                let temperature_2m_max: [Double?]?
                let temperature_2m_min: [Double?]?
                let precipitation_probability_max: [Int?]?
                let sunrise: [String?]?
                let sunset: [String?]?
                let uv_index_max: [Double?]?
            }
            let current: Current?
            let daily: Daily?
        }
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        parts?.queryItems = [
            .init(name: "latitude", value: String(spot.latitude)),
            .init(name: "longitude", value: String(spot.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max"),
            .init(name: "temperature_unit", value: "fahrenheit"),
            .init(name: "wind_speed_unit", value: "mph"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "16"),
        ]
        guard let url = parts?.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let forecast = try? JSONDecoder().decode(Forecast.self, from: data),
              let daily = forecast.daily, let dates = daily.time
        else { return nil }

        let link = SearchResult(
            title: "Open-Meteo forecast for \(spot.label)", url: "https://open-meteo.com", snippet: "", date: nil
        )
        var lines: [String] = []
        // "Now" only when today was asked for, not for a "tomorrow" that has already begun (after midnight).
        if ask.days == [0], ask.label == "Today" || ask.label == "Tonight",
           let now = forecast.current, let temp = now.temperature_2m {
            var line = "Now: \(describe(now.weather_code)), \(Int(temp.rounded()))°"
            if let feels = now.apparent_temperature, abs(feels - temp) >= 3 { line += " (feels like \(Int(feels.rounded()))°)" }
            if let wind = now.wind_speed_10m, wind >= 12 { line += ", wind \(Int(wind.rounded())) mph" }
            lines.append(line + ".")
        }
        for day in ask.days where day < dates.count {
            let high = daily.temperature_2m_max?[safe: day].flatMap { $0 }.map { "high \(Int($0.rounded()))°" }
            let low = daily.temperature_2m_min?[safe: day].flatMap { $0 }.map { "low \(Int($0.rounded()))°" }
            let rain = daily.precipitation_probability_max?[safe: day].flatMap { $0 }.map { "\($0)% chance of rain" }
            let sky = describe(daily.weather_code?[safe: day].flatMap { $0 })
            let details = [sky, high, low, rain].compactMap { $0 }.joined(separator: ", ")
            if ask.days.count > 1 || ask.label != "Today" && ask.label != "Tonight" {
                lines.append("- **\(dayName(dates[day], offset: day))**: \(details).")
            } else {
                lines.append("Today: \(details).")
            }
        }
        // One day asked about: add sun times, UV and (for today) air quality.
        if ask.days.count == 1, let day = ask.days.first {
            var extras: [String] = []
            if let rise = daily.sunrise?[safe: day].flatMap({ $0 }), let set = daily.sunset?[safe: day].flatMap({ $0 }) {
                extras.append("Sunrise \(clock(rise)), sunset \(clock(set))")
            }
            if let uv = daily.uv_index_max?[safe: day].flatMap({ $0 }) {
                extras.append("UV \(Int(uv.rounded())) (\(uvWord(uv)))")
            }
            if day == 0, let aqi = await airQuality(spot) {
                extras.append("Air quality \(aqi) (\(aqiWord(aqi)))")
            }
            // Its own paragraph, not run into the forecast line above.
            if !extras.isEmpty { lines.append("\n" + extras.joined(separator: " · ") + ".") }
        }
        let title = "**\(spot.label) · \(ask.label)**"
        return Answer(text: title + "\n\n" + lines.joined(separator: "\n"), source: link)
    }

    /// "2026-12-08T06:52" (local time at the place) → "6:52 AM".
    private static func clock(_ stamp: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let date = formatter.date(from: stamp) else { return stamp }
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    private static func uvWord(_ uv: Double) -> String {
        switch uv {
        case ..<3: "low"
        case ..<6: "moderate"
        case ..<8: "high"
        case ..<11: "very high"
        default: "extreme"
        }
    }

    private static func aqiWord(_ aqi: Int) -> String {
        switch aqi {
        case ...50: "good"
        case ...100: "moderate"
        case ...150: "unhealthy for sensitive groups"
        case ...200: "unhealthy"
        case ...300: "very unhealthy"
        default: "hazardous"
        }
    }

    /// The US AQI right now, from Open-Meteo's air-quality feed.
    private static func airQuality(_ spot: Spot) async -> Int? {
        struct Air: Decodable {
            struct Current: Decodable { let us_aqi: Double? }
            let current: Current?
        }
        var parts = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")
        parts?.queryItems = [
            .init(name: "latitude", value: String(spot.latitude)),
            .init(name: "longitude", value: String(spot.longitude)),
            .init(name: "current", value: "us_aqi"),
        ]
        guard let url = parts?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let air = try? JSONDecoder().decode(Air.self, from: data),
              let value = air.current?.us_aqi
        else { return nil }
        return Int(value.rounded())
    }

    private struct Spot {
        let latitude: Double
        let longitude: Double
        let label: String
    }

    /// Open-Meteo's place search. "Austin, TX" searches "Austin" and prefers the matching state.
    private static func locate(_ place: String) async -> Spot? {
        struct Results: Decodable {
            struct Place: Decodable {
                let name: String
                let latitude: Double
                let longitude: Double
                let admin1: String?
                let country_code: String?
            }
            let results: [Place]?
        }
        let pieces = place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = pieces.first, !name.isEmpty else { return nil }
        let region = pieces.count > 1 ? pieces[1].lowercased() : nil
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        parts?.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "10"),
                             .init(name: "language", value: "en")]
        guard let url = parts?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let found = try? JSONDecoder().decode(Results.self, from: data).results, !found.isEmpty
        else { return nil }
        let pick = found.first { candidate in
            guard let region else { return false }
            let admin = candidate.admin1?.lowercased() ?? ""
            return admin.hasPrefix(region) || stateAbbreviations[region] == admin
                || candidate.country_code?.lowercased() == region
        } ?? found.first { $0.country_code == "US" } ?? found[0]
        let suffix = pick.country_code == "US" ? (pick.admin1.flatMap { abbreviation(for: $0) } ?? pick.admin1) : pick.country_code
        return Spot(latitude: pick.latitude, longitude: pick.longitude,
                    label: [pick.name, suffix].compactMap { $0 }.joined(separator: ", "))
    }

    private static func dayName(_ iso: String, offset: Int) -> String {
        // After midnight "today" and "tomorrow" are ambiguous: name the day instead.
        let late = Calendar.current.component(.hour, from: Date()) < 5
        if offset == 0, !late { return "Today" }
        if offset == 1, !late { return "Tomorrow" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: iso) else { return iso }
        return date.formatted(.dateTime.weekday(.wide))
    }

    /// WMO weather codes in plain words.
    private static func describe(_ code: Int?) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Cloudy"
        case 45, 48: "Foggy"
        case 51, 53, 55, 56, 57: "Drizzle"
        case 61, 63, 66: "Rain"
        case 65, 67: "Heavy rain"
        case 71, 73, 77: "Snow"
        case 75: "Heavy snow"
        case 80, 81: "Showers"
        case 82: "Heavy showers"
        case 85, 86: "Snow showers"
        case 95: "Thunderstorms"
        case 96, 99: "Thunderstorms with hail"
        default: "—"
        }
    }

    private static let states: [String: String] = [
        "alabama": "AL", "alaska": "AK", "arizona": "AZ", "arkansas": "AR", "california": "CA", "colorado": "CO",
        "connecticut": "CT", "delaware": "DE", "florida": "FL", "georgia": "GA", "hawaii": "HI", "idaho": "ID",
        "illinois": "IL", "indiana": "IN", "iowa": "IA", "kansas": "KS", "kentucky": "KY", "louisiana": "LA",
        "maine": "ME", "maryland": "MD", "massachusetts": "MA", "michigan": "MI", "minnesota": "MN",
        "mississippi": "MS", "missouri": "MO", "montana": "MT", "nebraska": "NE", "nevada": "NV",
        "new hampshire": "NH", "new jersey": "NJ", "new mexico": "NM", "new york": "NY", "north carolina": "NC",
        "north dakota": "ND", "ohio": "OH", "oklahoma": "OK", "oregon": "OR", "pennsylvania": "PA",
        "rhode island": "RI", "south carolina": "SC", "south dakota": "SD", "tennessee": "TN", "texas": "TX",
        "utah": "UT", "vermont": "VT", "virginia": "VA", "washington": "WA", "west virginia": "WV",
        "wisconsin": "WI", "wyoming": "WY", "district of columbia": "DC",
    ]

    /// "tx" → "texas", for matching "Austin, TX".
    private static let stateAbbreviations: [String: String] = Dictionary(
        uniqueKeysWithValues: states.map { ($0.value.lowercased(), $0.key) }
    )

    private static func abbreviation(for state: String) -> String? { states[state.lowercased()] }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

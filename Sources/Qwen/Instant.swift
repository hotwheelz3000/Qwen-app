import Foundation

/// Free sources answered on the phone in about a second, with no model and no key, like the ESPN
/// scores and the weather: currency, dictionary, holidays, TV episodes, music, Wikipedia. Each
/// returns nil when the question isn't for it (or the source fails), and the normal path runs.
enum Instant {
    struct Answer: Sendable {
        let text: String
        let label: String
        let source: SearchResult
    }

    static func answer(_ question: String) async -> Answer? {
        let lower = question.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))
        if let answer = await currency(lower) { return answer }
        if let answer = await define(lower) { return answer }
        if let answer = await holiday(lower) { return answer }
        if let answer = await tv(lower, original: question) { return answer }
        if let answer = await music(lower) { return answer }
        if let answer = await wikipedia(lower) { return answer }
        return nil
    }

    // MARK: Shared

    private static func get<T: Decodable>(_ type: T.Type, _ url: URL?) async -> T? {
        guard let url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("QwenApp/1.0 (personal app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func url(_ base: String, _ items: [String: String]) -> URL? {
        var parts = URLComponents(string: base)
        parts?.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts?.url
    }

    private static func source(_ title: String, _ link: String) -> SearchResult {
        SearchResult(title: title, url: link, snippet: "", date: nil)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (0..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    // MARK: Currency (Frankfurter, European Central Bank rates)

    private static let currencies: [(names: [String], code: String)] = [
        (["usd", "dollar", "dollars", "us dollars", "us dollar", "bucks", "$"], "USD"),
        (["eur", "euro", "euros", "€"], "EUR"),
        (["gbp", "pound", "pounds", "british pounds", "quid", "sterling", "£"], "GBP"),
        (["jpy", "yen", "japanese yen", "¥"], "JPY"),
        (["cad", "canadian dollar", "canadian dollars"], "CAD"),
        (["aud", "australian dollar", "australian dollars"], "AUD"),
        (["mxn", "peso", "pesos", "mexican pesos", "mexican peso"], "MXN"),
        (["inr", "rupee", "rupees", "indian rupees"], "INR"),
        (["cny", "yuan", "rmb", "renminbi"], "CNY"),
        (["krw", "won", "korean won"], "KRW"),
        (["chf", "franc", "francs", "swiss francs"], "CHF"),
        (["brl", "real", "reais", "brazilian real"], "BRL"),
        (["zar", "rand", "south african rand"], "ZAR"),
        (["sek", "swedish krona", "kronor"], "SEK"),
        (["nok", "norwegian krone"], "NOK"),
        (["dkk", "danish krone"], "DKK"),
        (["nzd", "new zealand dollars", "new zealand dollar"], "NZD"),
        (["sgd", "singapore dollars", "singapore dollar"], "SGD"),
        (["hkd", "hong kong dollars", "hong kong dollar"], "HKD"),
        (["try", "lira", "turkish lira"], "TRY"),
        (["pln", "zloty"], "PLN"),
        (["thb", "baht"], "THB"),
        (["php", "philippine peso", "philippine pesos"], "PHP"),
        (["ils", "shekel", "shekels"], "ILS"),
    ]

    private static func currencyCode(_ name: String) -> String? {
        let key = name.trimmingCharacters(in: .whitespaces)
        return currencies.first { $0.names.contains(key) }?.code
    }

    private static func currency(_ lower: String) async -> Answer? {
        var amount = 1.0
        var from: String?
        var to: String?
        // "100 dollars in euros", "$50 to pesos", "convert 20 euros to usd"
        if let m = firstMatch(#"^(?:convert |how much is |what(?:'s| is) )?([$€£¥])?\s*([\d,]*\.?\d+)\s*([a-z $€£¥]+?)?\s+(?:in|to|into)\s+([a-z ]+?)$"#, in: lower) {
            amount = Double(m[2].replacingOccurrences(of: ",", with: "")) ?? 1
            from = currencyCode(m[1].isEmpty ? m[3] : m[1])
            to = currencyCode(m[4])
        } else if let m = firstMatch(#"^(?:what(?:'s| is) the )?(?:exchange rate (?:for|from|of) )?([a-z ]+?) (?:to|in|vs) ([a-z ]+?)(?: exchange)?(?: rate)?$"#, in: lower),
                  lower.contains("rate") || lower.contains("exchange") {
            from = currencyCode(m[1])
            to = currencyCode(m[2])
        }
        guard let from, let to, from != to else { return nil }
        struct Rates: Decodable {
            let date: String?
            let rates: [String: Double]?
        }
        guard let rates = await get(Rates.self, url("https://api.frankfurter.dev/v1/latest",
                                                   ["amount": String(amount), "from": from, "to": to])),
              let value = rates.rates?[to]
        else { return nil }
        let shown = value.formatted(.number.precision(.fractionLength(2)))
        let given = amount.formatted(.number.precision(.fractionLength(0...2)))
        return Answer(
            text: "\(given) \(from) = **\(shown) \(to)**\n\nEuropean Central Bank rate from \(rates.date ?? "today"). Banks and cards add a fee.",
            label: "CURRENCY",
            source: source("Frankfurter exchange rates", "https://frankfurter.dev")
        )
    }

    // MARK: Dictionary (Free Dictionary API)

    private static func define(_ lower: String) async -> Answer? {
        guard let m = firstMatch(#"^(?:define|definition of|meaning of|what does) ([a-z'\-]+)(?: mean)?$"#, in: lower)
            ?? firstMatch(#"^what(?:'s| is) the (?:definition|meaning) of ([a-z'\-]+)$"#, in: lower)
        else { return nil }
        let word = m[1]
        struct Entry: Decodable {
            struct Meaning: Decodable {
                struct Definition: Decodable {
                    let definition: String
                    let example: String?
                }
                let partOfSpeech: String?
                let definitions: [Definition]
            }
            let word: String
            let phonetic: String?
            let meanings: [Meaning]
        }
        let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
        guard let entries = await get([Entry].self, URL(string: "https://api.dictionaryapi.dev/api/v2/entries/en/\(encoded)")),
              let entry = entries.first
        else { return nil }
        var lines = ["**\(entry.word)**" + (entry.phonetic.map { "  \($0)" } ?? "")]
        for meaning in entry.meanings.prefix(3) {
            for definition in meaning.definitions.prefix(2) {
                var line = "- *\(meaning.partOfSpeech ?? "")* \(definition.definition)"
                if let example = definition.example { line += " (\"\(example)\")" }
                lines.append(line)
            }
        }
        return Answer(
            text: lines.joined(separator: "\n"), label: "DICTIONARY",
            source: source("Free Dictionary: \(entry.word)", "https://en.wiktionary.org/wiki/\(encoded)")
        )
    }

    // MARK: Holidays (Nager.Date for US federal holidays, plus common observances)

    private static func holiday(_ lower: String) async -> Answer? {
        let asksNext = lower.contains("next holiday") || lower.contains("upcoming holidays")
            || lower.contains("next federal holiday")
        let asksDay = firstMatch(#"\bis (today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday) a (?:federal |bank |public )?holiday"#, in: lower)
        let named = firstMatch(#"^(?:when(?:'s| is| does)|what (?:day|date) is) ([a-z'. ]+?)(?: this year| next year| in \d{4}| \d{4})?(?: start| fall)?$"#, in: lower)?[1]
        guard asksNext || asksDay != nil || named != nil else { return nil }

        let calendar = Calendar.current
        let now = Date()
        let year = calendar.component(.year, from: now)
        let all = await holidays(year) + (await holidays(year + 1))
        guard !all.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)
        let link = source("Nager.Date public holidays", "https://date.nager.at")

        if asksNext {
            let upcoming = all.filter { $0.date >= today && $0.federal }.prefix(3)
            let lines = upcoming.map { "- **\($0.name)**: \(longDate($0.date))" }
            return Answer(text: "Next US holidays:\n\n" + lines.joined(separator: "\n"), label: "HOLIDAYS", source: link)
        }
        if let day = asksDay?[1] {
            var target = today
            if day == "tomorrow" {
                target = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            } else if day != "today" {
                let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                if let index = names.firstIndex(of: day) {
                    let ahead = (index + 1 - calendar.component(.weekday, from: today) + 7) % 7
                    target = calendar.date(byAdding: .day, value: ahead, to: today) ?? today
                }
            }
            let hits = all.filter { calendar.isDate($0.date, inSameDayAs: target) }
            let when = day == "today" || day == "tomorrow" ? day.capitalized : longDate(target)
            if let hit = hits.first {
                let kind = hit.federal ? "a US federal holiday" : "an observance, not a day off for most people"
                return Answer(text: "Yes: \(when) is **\(hit.name)**, \(kind).", label: "HOLIDAYS", source: link)
            }
            return Answer(text: "No, \(when) isn't a US holiday.", label: "HOLIDAYS", source: link)
        }
        if let name = named {
            let wanted = normalizedHoliday(name)
            guard wanted.count >= 4,
                  let hit = all.first(where: { $0.date >= today && $0.keys.contains { $0 == wanted || $0.hasPrefix(wanted) } })
            else { return nil }
            let days = calendar.dateComponents([.day], from: today, to: hit.date).day ?? 0
            let away = days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
            return Answer(text: "**\(hit.name)** is \(longDate(hit.date)) (\(away)).", label: "HOLIDAYS", source: link)
        }
        return nil
    }

    private struct Holiday {
        let date: Date
        let name: String
        let federal: Bool
        let keys: [String]
    }

    private static func normalizedHoliday(_ text: String) -> String {
        var key = text.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "the ", with: "")
            .trimmingCharacters(in: .whitespaces)
        let aliases = [
            "4th of july": "independence day", "fourth of july": "independence day", "july 4th": "independence day",
            "mlk day": "martin luther king jr day", "mlk": "martin luther king jr day",
            "presidents day": "washingtons birthday", "xmas": "christmas", "new years": "new years day",
            "new years eve": "new years eve", "veterans day": "veterans day", "mothers day": "mothers day",
            "fathers day": "fathers day", "valentines day": "valentines day", "valentines": "valentines day",
            "st patricks day": "st patricks day", "st pattys day": "st patricks day", "indigenous peoples day": "columbus day",
        ]
        if let alias = aliases[key] { key = alias }
        return key
    }

    private static func holidays(_ year: Int) async -> [Holiday] {
        struct Item: Decodable {
            let date: String
            let localName: String?
            let name: String
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var list: [Holiday] = []
        if let items = await get([Item].self, URL(string: "https://date.nager.at/api/v3/PublicHolidays/\(year)/US")) {
            for item in items {
                guard let date = formatter.date(from: item.date) else { continue }
                let names = [item.name, item.localName ?? ""].map(normalizedHoliday).filter { !$0.isEmpty }
                if list.contains(where: { $0.date == date && $0.name == item.name }) { continue }
                list.append(Holiday(date: date, name: item.name, federal: true, keys: names))
            }
        }
        // Common days that aren't federal holidays.
        let calendar = Calendar(identifier: .gregorian)
        func day(_ month: Int, _ day: Int) -> Date? { calendar.date(from: DateComponents(year: year, month: month, day: day)) }
        func nth(_ n: Int, weekday: Int, month: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, weekday: weekday, weekdayOrdinal: n))
        }
        let extras: [(Date?, String)] = [
            (day(2, 14), "Valentine's Day"), (day(3, 17), "St. Patrick's Day"), (easter(year), "Easter"),
            (nth(2, weekday: 1, month: 5), "Mother's Day"), (nth(3, weekday: 1, month: 6), "Father's Day"),
            (day(10, 31), "Halloween"), (day(12, 24), "Christmas Eve"), (day(12, 31), "New Year's Eve"),
            (day(5, 5), "Cinco de Mayo"),
        ]
        for (date, name) in extras {
            guard let date else { continue }
            list.append(Holiday(date: date, name: name, federal: false, keys: [normalizedHoliday(name)]))
        }
        return list.sorted { $0.date < $1.date }
    }

    /// Western Easter (anonymous Gregorian algorithm).
    private static func easter(_ year: Int) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31, day = ((h + l - 7 * m + 114) % 31) + 1
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func longDate(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
    }

    // MARK: TV (TVmaze)

    private static func tv(_ lower: String, original: String) async -> Answer? {
        if lower.contains("on tv tonight") || lower == "what's on tonight" || lower == "whats on tonight"
            || lower.contains("tv schedule tonight") || lower.contains("what's on tv") {
            return await tonight()
        }
        guard let m = firstMatch(#"(?:next episode of|new episode of|when does|when is|when's|is there a new|when do new episodes of|when will) (.+?)(?: come out| come back| air| return| premiere| season \d+| next episode| new episode| episodes| on| out)*$"#, in: lower),
              lower.contains("episode") || lower.contains("season") || lower.contains("come back")
                || lower.contains("air") || lower.contains("premiere") || lower.contains("return")
        else { return nil }
        var name = m[1].replacingOccurrences(of: #"^(the show |the series )"#, with: "", options: .regularExpression)
        name = name.trimmingCharacters(in: .whitespaces)
        guard name.count >= 2 else { return nil }

        struct Show: Decodable {
            struct Network: Decodable { let name: String? }
            struct Links: Decodable {
                struct Link: Decodable { let href: String? }
                let nextepisode: Link?
                let previousepisode: Link?
            }
            let name: String
            let status: String?
            let url: String?
            let network: Network?
            let webChannel: Network?
            let _links: Links?
        }
        struct Episode: Decodable {
            let name: String?
            let season: Int?
            let number: Int?
            let airdate: String?
            let airstamp: String?
        }
        guard let show = await get(Show.self, url("https://api.tvmaze.com/singlesearch/shows", ["q": name])) else { return nil }
        let channel = show.network?.name ?? show.webChannel?.name
        func episodeURL(_ href: String?) -> URL? {
            guard let href else { return nil }
            return URL(string: href.replacingOccurrences(of: "http://", with: "https://"))
        }
        func describe(_ episode: Episode) -> String {
            let code = String(format: "S%02dE%02d", episode.season ?? 0, episode.number ?? 0)
            var when = episode.airdate ?? "date not set"
            if let stamp = episode.airstamp, let date = ISO8601DateFormatter().date(from: stamp) {
                when = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())
            }
            return "\(code) \"\(episode.name ?? "TBA")\", \(when)"
        }
        var lines = ["**\(show.name)**" + (channel.map { " · \($0)" } ?? "")]
        if let next = await get(Episode.self, episodeURL(show._links?.nextepisode?.href)) {
            lines.append("Next: \(describe(next))")
        } else if show.status == "Ended" {
            lines.append("The show has ended; no new episodes.")
        } else {
            lines.append("No next episode is scheduled yet (status: \(show.status ?? "unknown")).")
        }
        if let previous = await get(Episode.self, episodeURL(show._links?.previousepisode?.href)) {
            lines.append("Last: \(describe(previous))")
        }
        return Answer(text: lines.joined(separator: "\n\n"), label: "TVMAZE",
                      source: source("TVmaze: \(show.name)", show.url ?? "https://www.tvmaze.com"))
    }

    private static func tonight() async -> Answer? {
        struct Item: Decodable {
            struct Show: Decodable {
                struct Network: Decodable { let name: String? }
                let name: String
                let network: Network?
            }
            let airtime: String?
            let airstamp: String?
            let show: Show
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        guard let items = await get([Item].self, url("https://api.tvmaze.com/schedule",
                                                     ["country": "US", "date": formatter.string(from: Date())]))
        else { return nil }
        // Prime time (8-11 p.m. on the network's clock), one line per show, grouped by start time
        // in this phone's time zone, 12-hour clock.
        var seen = Set<String>()
        let prime = items.filter { ($0.airtime ?? "") >= "20:00" && ($0.airtime ?? "") < "23:00" }
            .filter { seen.insert($0.show.name).inserted }
            .prefix(18)
        guard !prime.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        let clock = DateFormatter()
        clock.dateFormat = "h:mm a"
        var groups: [(time: String, date: Date, shows: [String])] = []
        for item in prime {
            let date = item.airstamp.flatMap { parser.date(from: $0) } ?? .distantFuture
            let time = date == .distantFuture ? (item.airtime ?? "") : clock.string(from: date)
            let line = "- \(item.show.name)" + (item.show.network?.name.map { "  ·  \($0)" } ?? "")
            if let index = groups.firstIndex(where: { $0.time == time }) {
                groups[index].shows.append(line)
            } else {
                groups.append((time, date, [line]))
            }
        }
        let zone = TimeZone.current.abbreviation() ?? "your time"
        let body = groups.sorted { $0.date < $1.date }
            .map { "**\($0.time)**\n" + $0.shows.joined(separator: "\n") }
            .joined(separator: "\n\n")
        return Answer(text: "Tonight on TV (\(zone))\n\n" + body,
                      label: "TVMAZE", source: source("TVmaze schedule", "https://www.tvmaze.com/schedule"))
    }

    // MARK: Music (iTunes Search)

    private static func music(_ lower: String) async -> Answer? {
        if let m = firstMatch(#"^(?:who (?:sings|sang|made|wrote)) (.+)$"#, in: lower) {
            return await song(m[1])
        }
        guard let m = firstMatch(#"(?:latest|newest|new|last|recent) (?:album|albums|music|song|songs|single|release|releases|project) (?:by|from) (.+)$"#, in: lower)
            ?? firstMatch(#"^(.+?)(?:'s)? (?:latest|newest|new|last) (?:album|song|single|release|project)$"#, in: lower)
            ?? firstMatch(#"^(?:discography of|albums by) (.+)$"#, in: lower)
        else { return nil }
        return await albums(m[1])
    }

    private struct ITunes: Decodable {
        struct Item: Decodable {
            let wrapperType: String?
            let artistId: Int?
            let artistName: String?
            let collectionName: String?
            let trackName: String?
            let releaseDate: String?
            let collectionViewUrl: String?
            let trackViewUrl: String?
            let artistLinkUrl: String?
            let trackCount: Int?
        }
        let results: [Item]
    }

    private static func releaseDay(_ text: String?) -> String {
        guard let text, let date = ISO8601DateFormatter().date(from: text) else { return "" }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private static func albums(_ artist: String) async -> Answer? {
        guard let found = await get(ITunes.self, url("https://itunes.apple.com/search",
                                                     ["term": artist, "entity": "musicArtist", "limit": "1", "country": "US"])),
              let id = found.results.first?.artistId
        else { return nil }
        guard let lookup = await get(ITunes.self, url("https://itunes.apple.com/lookup",
                                                      ["id": String(id), "entity": "album", "limit": "50", "country": "US"]))
        else { return nil }
        let name = lookup.results.first?.artistName ?? artist
        let records = lookup.results.filter { $0.wrapperType == "collection" && $0.collectionName != nil }
            .sorted { ($0.releaseDate ?? "") > ($1.releaseDate ?? "") }
        var seen = Set<String>()
        let latest = records.filter {
            seen.insert(($0.collectionName ?? "").lowercased().replacingOccurrences(of: #" \(.*\)| - .*"#, with: "", options: .regularExpression)).inserted
        }.prefix(5)
        guard !latest.isEmpty else { return nil }
        let lines = latest.map { record in
            let kind = (record.trackCount ?? 0) <= 3 ? " (single)" : (record.trackCount ?? 0) <= 7 ? " (EP)" : ""
            return "- **\(record.collectionName ?? "")**\(kind), \(releaseDay(record.releaseDate))"
        }
        let link = latest.first?.collectionViewUrl ?? lookup.results.first?.artistLinkUrl ?? "https://music.apple.com"
        return Answer(text: "**\(name)**, latest releases:\n\n" + lines.joined(separator: "\n"),
                      label: "APPLE MUSIC", source: source("\(name) on Apple Music", link))
    }

    private static func song(_ title: String) async -> Answer? {
        guard let found = await get(ITunes.self, url("https://itunes.apple.com/search",
                                                     ["term": title, "entity": "song", "limit": "3", "country": "US"])),
              let top = found.results.first, let artist = top.artistName
        else { return nil }
        var text = "**\(top.trackName ?? title)** is by **\(artist)**"
        if let album = top.collectionName { text += ", from *\(album)*" }
        let day = releaseDay(top.releaseDate)
        if !day.isEmpty { text += " (\(day))" }
        text += "."
        let others = found.results.dropFirst().compactMap { item -> String? in
            guard let name = item.artistName, name != artist else { return nil }
            return "\(item.trackName ?? "") by \(name)"
        }
        if !others.isEmpty { text += "\n\nAlso matching: " + others.joined(separator: "; ") }
        return Answer(text: text, label: "APPLE MUSIC",
                      source: source("\(top.trackName ?? title) on Apple Music", top.trackViewUrl ?? "https://music.apple.com"))
    }

    // MARK: Wikipedia

    private static func wikipedia(_ lower: String) async -> Answer? {
        guard let m = firstMatch(#"^(?:who|what) (?:is|was|are|were) (.+)$"#, in: lower)
            ?? firstMatch(#"^(?:tell me about|wiki|wikipedia) (.+)$"#, in: lower)
        else { return nil }
        var subject = m[1]
        // Roles and current events change ("who is the president"): leave those to web search.
        if lower.hasPrefix("who") && subject.hasPrefix("the ") { return nil }
        for skip in ["best", "latest", "current", "now", "today", "price", "score", "weather", "difference",
                     " vs ", "should", "better", "worth", "your", "you", " my ", "happening", "going on", "time"]
        where subject.contains(skip) || lower.contains(" \(skip) ") {
            return nil
        }
        subject = subject.replacingOccurrences(of: #"^(a|an|the) "#, with: "", options: .regularExpression)
        guard subject.split(separator: " ").count <= 5, subject.count >= 2 else { return nil }

        struct Search: Decodable {
            struct Page: Decodable {
                let key: String
                let title: String
            }
            let pages: [Page]
        }
        struct Summary: Decodable {
            struct Links: Decodable {
                struct Desktop: Decodable { let page: String? }
                let desktop: Desktop?
            }
            let type: String?
            let title: String
            let extract: String?
            let content_urls: Links?
        }
        guard let search = await get(Search.self, url("https://en.wikipedia.org/w/rest.php/v1/search/title",
                                                      ["q": subject, "limit": "1"])),
              let page = search.pages.first
        else { return nil }
        // Only when the article is about what was asked, not a loose match.
        let title = page.title.lowercased()
        guard title == subject || title.hasPrefix(subject) || subject.hasPrefix(title) else { return nil }
        let key = page.key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? page.key
        guard let summary = await get(Summary.self, URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(key)")),
              summary.type == "standard", let extract = summary.extract, extract.count > 40
        else { return nil }
        // The first three sentences are plenty.
        var sentences: [String] = []
        extract.enumerateSubstrings(in: extract.startIndex..., options: .bySentences) { sentence, _, _, stop in
            if let sentence { sentences.append(sentence.trimmingCharacters(in: .whitespaces)) }
            if sentences.count == 3 { stop = true }
        }
        return Answer(
            text: sentences.joined(separator: " "), label: "WIKIPEDIA",
            source: source("Wikipedia: \(summary.title)", summary.content_urls?.desktop?.page ?? "https://en.wikipedia.org/wiki/\(key)")
        )
    }
}

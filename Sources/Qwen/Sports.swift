import Foundation

/// Scores straight from ESPN's public scoreboard feed (the one the ESPN app reads): every game for a
/// day, exact, in about a second, with no model involved. Used for "last night's NBA scores",
/// "Knicks score", "did the Lakers win". If the feed fails, the question goes to web search instead.
enum Sports {
    struct League: Sendable {
        let path: String      // e.g. "basketball/nba"
        let site: String      // e.g. "nba" for the espn.com scoreboard link
        let label: String     // e.g. "NBA"
    }

    static let leagues: [String: League] = [
        "nba": League(path: "basketball/nba", site: "nba", label: "NBA"),
        "wnba": League(path: "basketball/wnba", site: "wnba", label: "WNBA"),
        "nfl": League(path: "football/nfl", site: "nfl", label: "NFL"),
        "mlb": League(path: "baseball/mlb", site: "mlb", label: "MLB"),
        "nhl": League(path: "hockey/nhl", site: "nhl", label: "NHL"),
        "cfb": League(path: "football/college-football", site: "college-football", label: "College football"),
        "cbb": League(path: "basketball/mens-college-basketball", site: "mens-college-basketball", label: "College basketball"),
        "wcbb": League(path: "basketball/womens-college-basketball", site: "womens-college-basketball", label: "Women's college basketball"),
        "epl": League(path: "soccer/eng.1", site: "soccer", label: "Premier League"),
        "mls": League(path: "soccer/usa.1", site: "soccer", label: "MLS"),
        "ucl": League(path: "soccer/uefa.champions", site: "soccer", label: "Champions League"),
        "laliga": League(path: "soccer/esp.1", site: "soccer", label: "La Liga"),
        "seriea": League(path: "soccer/ita.1", site: "soccer", label: "Serie A"),
        "bundesliga": League(path: "soccer/ger.1", site: "soccer", label: "Bundesliga"),
        "ligue1": League(path: "soccer/fra.1", site: "soccer", label: "Ligue 1"),
        "ligamx": League(path: "soccer/mex.1", site: "soccer", label: "Liga MX"),
        "f1": League(path: "racing/f1", site: "f1", label: "Formula 1"),
        "ufc": League(path: "mma/ufc", site: "mma", label: "UFC"),
    ]

    /// Words that name a league.
    private static let leagueWords: [(String, String)] = [
        ("premier league", "epl"), ("epl", "epl"), ("mls", "mls"), ("champions league", "ucl"), ("ucl", "ucl"),
        ("la liga", "laliga"), ("serie a", "seriea"), ("bundesliga", "bundesliga"), ("ligue 1", "ligue1"),
        ("liga mx", "ligamx"), ("soccer", "epl"), ("formula 1", "f1"), ("formula one", "f1"), ("f1", "f1"),
        ("grand prix", "f1"), ("ufc", "ufc"), ("mma", "ufc"),
        ("women's college basketball", "wcbb"), ("womens college basketball", "wcbb"),
        ("wnba", "wnba"), ("nba", "nba"), ("nfl", "nfl"), ("mlb", "mlb"), ("baseball", "mlb"),
        ("nhl", "nhl"), ("hockey", "nhl"), ("college football", "cfb"), ("ncaaf", "cfb"),
        ("college basketball", "cbb"), ("ncaab", "cbb"), ("march madness", "cbb"),
        ("basketball", "nba"), ("football", "nfl"),
    ]

    /// Team nicknames that settle the league on their own.
    private static let teams: [String: String] = {
        var map: [String: String] = [:]
        for name in [
            "hawks", "celtics", "nets", "hornets", "bulls", "cavaliers", "cavs", "mavericks", "mavs", "nuggets",
            "pistons", "warriors", "rockets", "pacers", "clippers", "lakers", "grizzlies", "heat", "bucks",
            "timberwolves", "wolves", "pelicans", "knicks", "thunder", "magic", "76ers", "sixers", "suns",
            "trail blazers", "blazers", "kings", "spurs", "raptors", "jazz", "wizards",
        ] { map[name] = "nba" }
        for name in [
            "cardinals", "falcons", "ravens", "bills", "panthers", "bears", "bengals", "browns", "cowboys",
            "broncos", "lions", "packers", "texans", "colts", "jaguars", "chiefs", "raiders", "chargers", "rams",
            "dolphins", "vikings", "patriots", "saints", "giants", "jets", "eagles", "steelers", "49ers",
            "niners", "seahawks", "buccaneers", "bucs", "titans", "commanders",
        ] { map[name] = map[name] ?? "nfl" }
        let clubs: [(String, [String])] = [
            ("epl", ["arsenal", "chelsea", "liverpool", "man city", "manchester city", "man united", "man utd",
                     "manchester united", "tottenham", "newcastle", "aston villa", "everton", "west ham", "brighton",
                     "fulham", "brentford", "crystal palace", "wolverhampton", "nottingham forest", "bournemouth"]),
            ("mls", ["lafc", "la galaxy", "galaxy", "inter miami", "seattle sounders", "sounders", "atlanta united",
                     "nycfc", "red bulls", "columbus crew", "fc cincinnati"]),
            ("laliga", ["real madrid", "barcelona", "barca", "atletico madrid", "sevilla", "real sociedad", "villarreal"]),
            ("seriea", ["juventus", "inter milan", "ac milan", "napoli", "roma", "lazio", "atalanta"]),
            ("bundesliga", ["bayern", "bayern munich", "dortmund", "leverkusen"]),
            ("ligue1", ["psg", "paris saint-germain", "marseille", "lyon", "monaco"]),
        ]
        for (league, names) in clubs {
            for name in names { map[name] = map[name] ?? league }
        }
        return map
    }()

    /// Words that ask for a result.
    private static let scoreWords = [
        "score", "scores", "game", "games", "result", "results", "won", "win", "lose", "lost", "beat",
        "final", "scoreboard", "match", "matches", "fixtures", "race", "results", "qualifying", "fight",
        "fights", "winner", "scorer", "scorers", "leaders", "leader", "stats", "points", "rebounds",
        "assists", "performers", "scored",
    ]

    /// Words that ask for players' numbers, not just the score.
    private static let statWords: [(String, String)] = [
        ("rebound", "rebounds"), ("assist", "assists"), ("scorer", "points"), ("scored", "points"),
        ("points", "points"), ("leader", "points"), ("leading", "points"), ("stats", "points"),
        ("performer", "points"), ("best player", "points"), ("dropped", "points"),
    ]

    struct Ask: Sendable {
        let league: League
        let date: Date
        /// A team nickname to keep, or nil for every game.
        let team: String?
        /// ESPN's stat category to show leaders for ("points", "rebounds", "assists"), or nil for scores only.
        let stat: String?
        let dayLabel: String
    }

    /// nil unless the question asks for a score in a league (or about a team) this covers.
    static func ask(in question: String) -> Ask? {
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard scoreWords.contains(where: { words.contains($0) }) else { return nil }
        // Anything that needs reading or opinion (odds, predictions, analysis) goes to the web.
        for skip in ["predict", "odds", "spread", "bet", "why", "analysis", "injur", "trade", "draft"] where lower.contains(skip) {
            return nil
        }
        var key = leagueWords.first { lower.contains($0.0) }?.1
        let team = teams.keys.sorted { $0.count > $1.count }.first { name in
            lower.range(of: #"\b\#(name)\b"#, options: .regularExpression) != nil
        }
        if key == nil, let team { key = teams[team] }
        guard let key, let league = leagues[key] else { return nil }

        let calendar = Calendar.current
        let now = Date()
        // Before 5 a.m., "today" and "last night" both mean the day that just ended.
        let early = calendar.component(.hour, from: now) < 5
        let today = early ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        var date = today
        var dayLabel = early ? "Last night" : "Today"
        if lower.contains("last night") || lower.contains("yesterday") {
            if !early { date = calendar.date(byAdding: .day, value: -1, to: today) ?? today }
            dayLabel = lower.contains("yesterday") ? "Yesterday" : "Last night"
        } else if lower.contains("tomorrow") {
            date = calendar.date(byAdding: .day, value: 1, to: early ? now : today) ?? today
            dayLabel = "Tomorrow"
        }
        let stat = statWords.first { lower.contains($0.0) }?.1
        return Ask(league: league, date: date, team: team, stat: stat, dayLabel: dayLabel)
    }

    struct Answer: Sendable {
        let text: String
        let source: SearchResult
    }

    /// Nicknames whose ESPN name is spelled differently.
    private static let clubAliases: [String: String] = [
        "man city": "manchester city", "man united": "manchester united", "man utd": "manchester united",
        "barca": "barcelona", "psg": "paris saint-germain", "bayern": "bayern munich", "inter milan": "internazionale",
        "wolverhampton": "wolverhampton", "galaxy": "la galaxy", "nycfc": "new york city fc",
        "red bulls": "new york red bulls", "sounders": "seattle sounders",
    ]

    /// The day's games as a short list, or nil when the feed can't be read (then web search runs).
    static func answer(_ ask: Ask) async -> Answer? {
        struct Feed: Decodable {
            struct Event: Decodable {
                struct Status: Decodable {
                    struct Kind: Decodable {
                        let state: String?
                        let shortDetail: String?
                    }
                    let type: Kind?
                }
                struct Session: Decodable { let abbreviation: String? }
                struct Competition: Decodable {
                    struct Competitor: Decodable {
                        struct Team: Decodable {
                            let displayName: String?
                            let shortDisplayName: String?
                        }
                        struct Category: Decodable {
                            struct Leader: Decodable {
                                struct Athlete: Decodable {
                                    let displayName: String?
                                    let shortName: String?
                                }
                                let displayValue: String?
                                let value: Double?
                                let athlete: Athlete?
                            }
                            let name: String?
                            let leaders: [Leader]?
                        }
                        struct Person: Decodable {
                            let displayName: String?
                            let shortName: String?
                        }
                        let homeAway: String?
                        let score: String?
                        let winner: Bool?
                        let team: Team?
                        let leaders: [Category]?
                        let athlete: Person?
                        let order: Int?
                    }
                    let competitors: [Competitor]?
                    let type: Session?
                    let status: Status?
                }
                let name: String?
                let date: String?
                let status: Status?
                let competitions: [Competition]?
            }
            let events: [Event]?
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let stamp = formatter.string(from: ask.date)
        // Races and fight cards are weekly events: ESPN's default feed is the latest or next one.
        let individual = ask.league.path.hasPrefix("racing/") || ask.league.path.hasPrefix("mma/")
        let query = individual ? "" : "?dates=\(stamp)"
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(ask.league.path)/scoreboard\(query)")
        else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let feed = try? JSONDecoder().decode(Feed.self, from: data)
        else { return nil }

        // A race weekend or a fight card: ESPN lists people, not teams.
        if individual {
            guard let event = feed.events?.first else { return nil }
            let link = "https://www.espn.com/\(ask.league.site)/"
            let title = "**\(event.name ?? ask.league.label)**"
            let source = SearchResult(title: "ESPN \(ask.league.label)", url: link, snippet: "", date: nil)
            func name(_ competitor: Feed.Event.Competition.Competitor) -> String {
                competitor.athlete?.displayName ?? competitor.athlete?.shortName ?? competitor.team?.displayName ?? "?"
            }
            if ask.league.path.hasPrefix("racing/") {
                let sessions = event.competitions ?? []
                // The race if it has finished, else the latest finished session, else the schedule.
                let finished = sessions.filter { $0.status?.type?.state == "post" && !($0.competitors ?? []).isEmpty }
                if let session = finished.first(where: { $0.type?.abbreviation == "Race" }) ?? finished.last {
                    let order = (session.competitors ?? []).sorted { ($0.order ?? 99) < ($1.order ?? 99) }.prefix(10)
                    let lines = order.enumerated().map { index, driver in "\(index + 1). \(name(driver))" }
                    return Answer(text: "\(title) · \(session.type?.abbreviation ?? "Session") results\n\n"
                        + lines.joined(separator: "\n"), source: source)
                }
                let upcoming = sessions.map { session -> String in
                    let label = session.type?.abbreviation ?? "Session"
                    let when = session.status?.type?.shortDetail ?? ""
                    return "- \(label): \(when)"
                }
                return Answer(text: "\(title)\n\n" + upcoming.joined(separator: "\n"), source: source)
            }
            // UFC: main event first.
            let fights = (event.competitions ?? []).reversed().compactMap { fight -> String? in
                let pair = (fight.competitors ?? []).sorted { ($0.order ?? 0) < ($1.order ?? 0) }
                guard pair.count == 2 else { return nil }
                let weight = fight.type?.abbreviation.map { " · \($0)" } ?? ""
                if fight.status?.type?.state == "post", let winner = pair.first(where: { $0.winner == true }),
                   let loser = pair.first(where: { $0.winner != true }) {
                    return "- **\(name(winner))** def. \(name(loser))\(weight)"
                }
                return "- \(name(pair[0])) vs \(name(pair[1]))\(weight)"
            }
            guard !fights.isEmpty else { return nil }
            var heading = title
            if let date = event.date.flatMap({ ISO8601DateFormatter.espn.date(from: $0) }) {
                heading += " · \(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))"
            }
            return Answer(text: heading + "\n\n" + fights.prefix(8).joined(separator: "\n"), source: source)
        }

        var lines: [String] = []
        // (player, team, value) for the stat asked about, across every game.
        var standouts: [(name: String, team: String, value: Double, shown: String)] = []
        for event in feed.events ?? [] {
            let teams = event.competitions?.first?.competitors ?? []
            guard let away = teams.first(where: { $0.homeAway == "away" }) ?? teams.first,
                  let home = teams.first(where: { $0.homeAway == "home" }) ?? teams.last
            else { continue }
            let names = [away, home].map { ($0.team?.shortDisplayName ?? $0.team?.displayName ?? "?") }
            if let team = ask.team {
                let full = [away, home].map { ($0.team?.displayName ?? "").lowercased() }.joined(separator: " ")
                let alias = clubAliases[team]
                guard full.contains(team) || alias.map({ full.contains($0) }) == true || (team == "sixers" && full.contains("76ers"))
                    || (team == "cavs" && full.contains("cavaliers")) || (team == "mavs" && full.contains("mavericks"))
                    || (team == "wolves" && full.contains("timberwolves")) || (team == "niners" && full.contains("49ers"))
                    || (team == "bucs" && full.contains("buccaneers"))
                else { continue }
            }
            let state = event.status?.type?.state ?? ""
            let detail = event.status?.type?.shortDetail ?? ""
            if state == "pre" {
                lines.append("- \(names[0]) at \(names[1]) · \(detail)")
            } else {
                // Winner first, in bold, when the game is over.
                let pair = [(away, names[0]), (home, names[1])]
                let ordered = state == "post" && home.winner == true ? pair.reversed() : pair
                let parts = ordered.map { competitor, name in
                    let text = "\(name) \(competitor.score ?? "-")"
                    return state == "post" && competitor.winner == true ? "**\(text)**" : text
                }
                lines.append("- \(parts.joined(separator: ", ")) · \(detail)")
                if let stat = ask.stat {
                    var bits: [String] = []
                    for (competitor, team) in ordered {
                        guard let leader = competitor.leaders?.first(where: { $0.name == stat })?.leaders?.first,
                              let name = leader.athlete?.shortName ?? leader.athlete?.displayName
                        else { continue }
                        let shown = leader.displayValue ?? "\(Int(leader.value ?? 0))"
                        bits.append("\(name) \(shown)")
                        standouts.append((name, team, leader.value ?? Double(shown) ?? 0, shown))
                    }
                    if !bits.isEmpty { lines.append("  - \(bits.joined(separator: " · "))") }
                }
            }
        }

        let day = ask.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        let link = "https://www.espn.com/\(ask.league.site)/scoreboard/_/date/\(stamp)"
        let source = SearchResult(title: "ESPN \(ask.league.label) scoreboard, \(day)", url: link, snippet: "", date: nil)
        if lines.isEmpty {
            let who = ask.team.map { "The \($0.capitalized) didn't play" } ?? "No \(ask.league.label) games"
            return Answer(text: "\(who) \(ask.dayLabel.lowercased()) (\(day)).", source: source)
        }
        var text = "**\(ask.league.label), \(day)**\n\n"
        if let stat = ask.stat, !standouts.isEmpty {
            let top = standouts.sorted { $0.value > $1.value }.prefix(5)
            text += "**Top \(stat)**\n" + top.map { "- \($0.name) (\($0.team)) \($0.shown)" }.joined(separator: "\n")
            text += "\n\n**Games**\n"
        }
        return Answer(text: text + lines.joined(separator: "\n"), source: source)
    }
}

private extension ISO8601DateFormatter {
    /// ESPN dates like "2026-12-12T22:00Z" (no seconds).
    static var espn: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone]
        return formatter
    }
}

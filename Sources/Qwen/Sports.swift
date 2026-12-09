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
        "assists", "performers", "scored", "play", "plays", "playing", "schedule", "kickoff", "tipoff",
    ]

    /// Words that ask for players' numbers, not just the score.
    private static let statWords: [(String, String)] = [
        ("rebound", "rebounds"), ("assist", "assists"), ("scorer", "points"), ("scored", "points"),
        ("points", "points"), ("leader", "points"), ("leading", "points"), ("stats", "points"),
        ("performer", "points"), ("best player", "points"), ("dropped", "points"),
    ]

    struct Ask: Sendable {
        let league: League
        var date: Date
        /// A team nickname to keep, or nil for every game.
        let team: String?
        /// ESPN's stat category to show leaders for ("points", "rebounds", "assists"), or nil for scores only.
        let stat: String?
        var dayLabel: String
        /// "Next Warriors game", "when is the next NBA game": what's next, not a day's scores.
        var next = false
        /// The day was said ("last night", "tomorrow", "Friday"): don't look at another day.
        var dayNamed = false
        /// Asks for results ("who won", "score"), not the schedule.
        var results = false
    }

    /// nil unless the question asks for a score in a league (or about a team) this covers.
    static func ask(in question: String) -> Ask? {
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard scoreWords.contains(where: { words.contains($0) }) else { return nil }
        // Anything that needs reading or opinion (odds, predictions, analysis) goes to the web.
        // So do questions about playing a sport yourself ("where can I play soccer near me").
        for skip in ["predict", "odds", "spread", "bet", "why", "analysis", "injur", "trade", "draft", "how to play",
                     "near me", "where can i", "rules of", "learn to", "video game", "2k", "fantasy"] where lower.contains(skip) {
            return nil
        }
        var key = leagueWords.first { lower.contains($0.0) }?.1
        let team = teams.keys.sorted { $0.count > $1.count }.first { name in
            lower.range(of: #"\b\#(name)\b"#, options: .regularExpression) != nil
        }
        if key == nil, let team { key = teams[team] }
        guard let key, let league = leagues[key] else { return nil }

        // When: one reading of time words for the whole app (TimeIntent).
        let intent = TimeIntent.read(question)
        let stat = statWords.first { lower.contains($0.0) }?.1
        var ask = Ask(league: league, date: intent.date(), team: team, stat: stat, dayLabel: intent.label)
        ask.next = intent.mode == .next
        ask.results = intent.mode == .past || ["score", "won", "win", "beat", "final", "result"].contains { lower.contains($0) }
        ask.dayNamed = !["Today", "Last night"].contains(intent.label) || lower.contains("last night") || lower.contains("tonight")
            || lower.contains("today")
        return ask
    }

    struct Answer: Sendable {
        let text: String
        let source: SearchResult
    }

    // MARK: One player's line ("how many points did Steph Curry score tonight")

    struct PlayerAsk: Sendable {
        let name: String
        let league: League
        let date: Date
        /// The day was said ("last night", "yesterday"): don't look at another day.
        let dateGiven: Bool
    }

    static func playerAsk(in question: String) -> PlayerAsk? {
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))
        let patterns = [
            #"how many (?:points|rebounds|assists|threes|3s|3 pointers|boards|dimes) did (.+?) (?:score|have|get|grab|drop|make|put up|finish with)"#,
            #"how (?:did|is) (.+?) (?:do|play|doing|playing)\b"#,
            #"what did (.+?) (?:score|finish with|put up|have)"#,
            #"^(.+?)(?:'s)? (?:stats|stat line|box score|points)\b"#,
        ]
        var name: String?
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
                  let range = Range(match.range(at: 1), in: lower)
            else { continue }
            name = String(lower[range])
            break
        }
        guard var name else { return nil }
        for word in ["tonight", "last night", "yesterday", "today", "in the game", "against the .*", "vs .*",
                     "this season", "so far"] {
            name = name.replacingOccurrences(of: #"\s*\b"# + word + #"$"#, with: "", options: .regularExpression)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        // A team ("how did the Knicks do") goes to the scoreboard instead.
        let bare = name.replacingOccurrences(of: #"^the "#, with: "", options: .regularExpression)
        guard name.count >= 3, name.split(separator: " ").count <= 4, teams[bare] == nil, !bare.hasPrefix("the "),
              !["he", "she", "they", "it", "you", "i", "we"].contains(bare)
        else { return nil }
        // Basketball box scores only (NBA unless another league is named).
        if ["nfl", "football", "mlb", "baseball", "nhl", "hockey", "soccer"].contains(where: { lower.contains($0) }) {
            return nil
        }
        let key = lower.contains("wnba") ? "wnba" : lower.contains("college") ? "cbb" : "nba"
        guard let league = leagues[key] else { return nil }

        let intent = TimeIntent.read(question)
        let date = intent.date()
        let given = ["last night", "yesterday", "tonight", "today"].contains { lower.contains($0) }
        return PlayerAsk(name: bare, league: league, date: date, dateGiven: given)
    }

    static func playerAnswer(_ ask: PlayerAsk) async -> Answer? {
        if let found = await playerLine(ask, on: ask.date) { return found }
        guard !ask.dateGiven, let earlier = Calendar.current.date(byAdding: .day, value: -1, to: ask.date) else { return nil }
        return await playerLine(ask, on: earlier)
    }

    private struct Board: Decodable {
        struct Event: Decodable {
            struct Status: Decodable {
                struct Kind: Decodable {
                    let state: String?
                    let shortDetail: String?
                }
                let type: Kind?
            }
            struct Competition: Decodable {
                struct Competitor: Decodable {
                    struct Team: Decodable {
                        let shortDisplayName: String?
                        let displayName: String?
                    }
                    let homeAway: String?
                    let score: String?
                    let winner: Bool?
                    let team: Team?
                }
                let competitors: [Competitor]?
            }
            let id: String
            let date: String?
            let status: Status?
            let competitions: [Competition]?
        }
        let events: [Event]?
    }

    /// ESPN scoreboards for several days at once (in parallel), keyed by days from today.
    private static func boards(_ league: League, days: Range<Int>) async -> [Int: Board] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let base = "https://site.api.espn.com/apis/site/v2/sports/\(league.path)/scoreboard?dates="
        let stamps = days.compactMap { offset -> (Int, String)? in
            Calendar.current.date(byAdding: .day, value: offset, to: Date()).map { (offset, formatter.string(from: $0)) }
        }
        return await withTaskGroup(of: (Int, Board?).self) { group in
            for (offset, stamp) in stamps {
                group.addTask {
                    guard let url = URL(string: base + stamp) else { return (offset, nil) }
                    var request = URLRequest(url: url, timeoutInterval: 10)
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    guard let (data, _) = try? await URLSession.shared.data(for: request) else { return (offset, nil) }
                    return (offset, try? JSONDecoder().decode(Board.self, from: data))
                }
            }
            var found: [Int: Board] = [:]
            for await (offset, board) in group { if let board { found[offset] = board } }
            return found
        }
    }

    /// "7:00 PM" or "Wed 7:00 PM", in the phone's time zone, always 12-hour.
    static func localTime(_ stamp: String?, withDay: Bool) -> String? {
        guard let stamp, let date = ISO8601DateFormatter.espn.date(from: stamp) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.amSymbol = "AM"
        formatter.pmSymbol = "PM"
        formatter.dateFormat = withDay ? "EEE, MMM d · h:mm a" : "h:mm a"
        return formatter.string(from: date)
    }

    private static func matches(_ competitor: Board.Event.Competition.Competitor, team: String) -> Bool {
        let wanted = clubAliases[team] ?? team
        let names = [competitor.team?.displayName, competitor.team?.shortDisplayName].compactMap { $0?.lowercased() }
        return names.contains { $0.contains(wanted) || $0.contains(team) }
            || (fullNames[team].map { full in names.contains { $0.contains(full) } } ?? false)
    }

    /// Nicknames ESPN spells differently.
    private static let fullNames = ["sixers": "76ers", "cavs": "cavaliers", "mavs": "mavericks", "wolves": "timberwolves",
                                    "niners": "49ers", "bucs": "buccaneers"]

    /// The team's next game (or the one on now): looks at today and up to two weeks ahead.
    private static func nextGame(team: String, league: League) async -> Answer? {
        // A week at a time, in parallel: the next game is almost always in the first.
        for window in [0..<7, 7..<15] {
            let found = await boards(league, days: window)
            for offset in window.sorted() {
                guard let board = found[offset] else { continue }
                for event in board.events ?? [] where event.status?.type?.state != "post" {
                    let teams = event.competitions?.first?.competitors ?? []
                    guard let mine = teams.first(where: { matches($0, team: team) }),
                          let other = teams.first(where: { $0.homeAway != mine.homeAway })
                    else { continue }
                    let us = mine.team?.shortDisplayName ?? team.capitalized
                    let them = other.team?.shortDisplayName ?? "?"
                    let home = mine.homeAway == "home"
                    let when = localTime(event.date, withDay: true) ?? event.status?.type?.shortDetail ?? ""
                    let text: String
                    if event.status?.type?.state == "in" {
                        let score = teams.map { "\($0.team?.shortDisplayName ?? "?") \($0.score ?? "-")" }.joined(separator: ", ")
                        text = "The **\(us)** are playing now \(home ? "at home vs" : "at") the \(them): \(score) · \(event.status?.type?.shortDetail ?? "")"
                    } else {
                        text = "Next **\(us)** game: \(home ? "**home** vs the \(them)" : "**away** at the \(them)"), \(when)."
                    }
                    let link = "https://www.espn.com/\(league.site)/game/_/gameId/\(event.id)"
                    return Answer(text: text, source: SearchResult(title: "ESPN schedule", url: link, snippet: "", date: nil))
                }
            }
        }
        return nil
    }

    /// The league's next games that haven't finished: games on now, then the next day with
    /// games still to play (up to two weeks ahead), with local 12-hour start times.
    private static func nextSlate(_ league: League, limit: Int = 15) async -> (lines: [String], day: Date)? {
        for window in [0..<7, 7..<15] {
            let found = await boards(league, days: window)
            for offset in window.sorted() {
                guard let board = found[offset] else { continue }
                let open = (board.events ?? []).filter { $0.status?.type?.state != "post" }
                guard !open.isEmpty else { continue }
                let lines = open.prefix(limit).map { event -> String in
                    let teams = event.competitions?.first?.competitors ?? []
                    let away = teams.first { $0.homeAway == "away" }?.team?.shortDisplayName ?? "?"
                    let home = teams.first { $0.homeAway == "home" }?.team?.shortDisplayName ?? "?"
                    if event.status?.type?.state == "in" {
                        let score = teams.map { "\($0.team?.shortDisplayName ?? "?") \($0.score ?? "-")" }.joined(separator: ", ")
                        return "- \(score) · \(event.status?.type?.shortDetail ?? "Live")"
                    }
                    return "- \(away) at \(home) · \(localTime(event.date, withDay: false) ?? event.status?.type?.shortDetail ?? "")"
                }
                let day = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
                return (lines, day)
            }
        }
        return nil
    }

    private static func slateAnswer(_ league: League) async -> Answer? {
        guard let slate = await nextSlate(league) else { return nil }
        // Same day words as the rest of the app (after midnight, "tomorrow" is the day under way).
        let offset = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                                     to: Calendar.current.startOfDay(for: slate.day)).day ?? 0
        let day = TimeIntent.dayLabel(offset, now: Date(), calendar: .current)
        let date = slate.day.formatted(.dateTime.month(.abbreviated).day())
        let link = "https://www.espn.com/\(league.site)/schedule"
        return Answer(text: "**Next \(league.label) games · \(day), \(date)**\n\n" + slate.lines.joined(separator: "\n"),
                      source: SearchResult(title: "ESPN \(league.label) schedule", url: link, snippet: "", date: nil))
    }

    private struct Summary: Decodable {
        struct Box: Decodable {
            struct Side: Decodable {
                struct Team: Decodable { let shortDisplayName: String? }
                struct Group: Decodable {
                    struct Player: Decodable {
                        struct Person: Decodable { let displayName: String? }
                        let athlete: Person?
                        let stats: [String]?
                        let didNotPlay: Bool?
                        let reason: String?
                    }
                    let labels: [String]?
                    let athletes: [Player]?
                }
                let team: Team?
                let statistics: [Group]?
            }
            let players: [Side]?
        }
        let boxscore: Box?
    }

    private static func playerLine(_ ask: PlayerAsk, on date: Date) async -> Answer? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let base = "https://site.api.espn.com/apis/site/v2/sports/\(ask.league.path)"
        guard let boardURL = URL(string: "\(base)/scoreboard?dates=\(formatter.string(from: date))"),
              let (data, _) = try? await URLSession.shared.data(from: boardURL),
              let board = try? JSONDecoder().decode(Board.self, from: data)
        else { return nil }
        let games = (board.events ?? []).filter { $0.status?.type?.state != "pre" }
        let tokens = ask.name.split(separator: " ").map(String.init)

        // Every game's box score at once; the first one with the player wins.
        let found: (Board.Event, Summary.Box.Side, Summary.Box.Side.Group.Player, [String])? = await withTaskGroup(
            of: (Board.Event, Summary.Box.Side, Summary.Box.Side.Group.Player, [String])?.self
        ) { group in
            for game in games {
                group.addTask {
                    guard let url = URL(string: "\(base)/summary?event=\(game.id)"),
                          let (data, _) = try? await URLSession.shared.data(from: url),
                          let summary = try? JSONDecoder().decode(Summary.self, from: data)
                    else { return nil }
                    for side in summary.boxscore?.players ?? [] {
                        for stats in side.statistics ?? [] {
                            for player in stats.athletes ?? [] {
                                let full = (player.athlete?.displayName ?? "").lowercased()
                                if tokens.allSatisfy({ full.contains($0) }) {
                                    return (game, side, player, stats.labels ?? [])
                                }
                            }
                        }
                    }
                    return nil
                }
            }
            for await result in group where result != nil {
                group.cancelAll()
                return result
            }
            return nil
        }
        guard let (game, side, player, labels) = found else { return nil }

        let name = player.athlete?.displayName ?? ask.name.capitalized
        var text = "**\(name)**"
        if player.didNotPlay == true {
            text += " didn't play" + (player.reason.map { " (\($0.lowercased()))" } ?? "") + "."
        } else if let stats = player.stats, !stats.isEmpty {
            func value(_ label: String) -> String? {
                labels.firstIndex(of: label).flatMap { stats.indices.contains($0) ? stats[$0] : nil }
            }
            var line = ["PTS", "REB", "AST"].compactMap { label in value(label).map { "\($0) \(label)" } }
            if let steals = value("STL"), steals != "0" { line.append("\(steals) STL") }
            if let blocks = value("BLK"), blocks != "0" { line.append("\(blocks) BLK") }
            text += ": " + line.joined(separator: ", ")
            let shooting = [value("FG").map { "\($0) FG" }, value("3PT").map { "\($0) 3PT" }].compactMap { $0 }
            if !shooting.isEmpty { text += " (" + shooting.joined(separator: ", ") + ")" }
            if let minutes = value("MIN") { text += " in \(minutes) min" }
            text += "."
        }

        // The game: winner first and bold once it's over.
        let teams = game.competitions?.first?.competitors ?? []
        let state = game.status?.type?.state ?? ""
        let mine = side.team?.shortDisplayName ?? ""
        let opponent = teams.first { $0.team?.shortDisplayName != mine }?.team?.shortDisplayName ?? "?"
        let ordered = state == "post" ? teams.sorted { ($0.winner == true) && ($1.winner != true) } : teams
        let score = ordered.map { competitor -> String in
            let text = "\(competitor.team?.shortDisplayName ?? "?") \(competitor.score ?? "-")"
            return state == "post" && competitor.winner == true ? "**\(text)**" : text
        }.joined(separator: ", ")
        let day = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        text += "\n\n\(mine) vs \(opponent), \(day): \(score) · \(game.status?.type?.shortDetail ?? "")"
        let link = "https://www.espn.com/\(ask.league.site)/game/_/gameId/\(game.id)"
        return Answer(text: text, source: SearchResult(title: "ESPN box score", url: link, snippet: "", date: nil))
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

        let individual = ask.league.path.hasPrefix("racing/") || ask.league.path.hasPrefix("mma/")
        if ask.next, !individual {
            if let team = ask.team { return await nextGame(team: team, league: ask.league) }
            return await slateAnswer(ask.league)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let stamp = formatter.string(from: ask.date)
        // Races and fight cards are weekly events: ESPN's default feed is the latest or next one.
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
        var upcoming = 0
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
                guard full.contains(team) || alias.map({ full.contains($0) }) == true
                    || fullNames[team].map({ full.contains($0) }) == true
                else { continue }
            }
            let state = event.status?.type?.state ?? ""
            let detail = event.status?.type?.shortDetail ?? ""
            if state == "pre" {
                upcoming += 1
                let start = localTime(event.date, withDay: false) ?? detail
                lines.append("- \(names[0]) at \(names[1]) · \(start)")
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
        // "Who won" with no day named, and nothing has finished today yet: the day before.
        if ask.results, !ask.dayNamed, ask.dayLabel == "Today", lines.count == upcoming,
           let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: ask.date) {
            var before = ask
            before.date = dayBefore
            before.dayLabel = "Yesterday"
            before.dayNamed = true
            if let earlier = await Self.answer(before), !earlier.text.contains("didn't play"), !earlier.text.hasPrefix("No ") {
                return earlier
            }
        }
        if lines.isEmpty {
            let who = ask.team.map { "The \($0.capitalized) didn't play" } ?? "No \(ask.league.label) games"
            var text = "\(who) \(ask.dayLabel.lowercased()) (\(day))."
            // Say what's next instead of stopping there.
            if ask.team == nil, ask.dayLabel != "Yesterday", ask.dayLabel != "Last night", let next = await slateAnswer(ask.league) {
                text += "\n\n" + next.text
            } else if let team = ask.team, let next = await nextGame(team: team, league: ask.league) {
                text += " " + next.text
            }
            return Answer(text: text, source: source)
        }
        var text = "**\(ask.league.label), \(day)**\n\n"
        if let stat = ask.stat, !standouts.isEmpty {
            let top = standouts.sorted { $0.value > $1.value }.prefix(5)
            text += "**Top \(stat)**\n" + top.map { "- \($0.name) (\($0.team)) \($0.shown)" }.joined(separator: "\n")
            text += "\n\n**Games**\n"
        }
        text += lines.joined(separator: "\n")
        // Today's games are all over: the next ones underneath.
        if ask.team == nil, ask.stat == nil, upcoming == 0, ["Today", "Tonight", "Last night"].contains(ask.dayLabel),
           Calendar.current.isDate(ask.date, inSameDayAs: Date())
            || (ask.dayLabel == "Last night" && Calendar.current.component(.hour, from: Date()) < 5),
           let next = await slateAnswer(ask.league), !next.text.contains("Today") {
            text += "\n\n" + next.text
        }
        return Answer(text: text, source: source)
    }
}

private extension ISO8601DateFormatter {
    /// ESPN dates like "2026-12-12T22:00Z" (no seconds) or with seconds, in UTC.
    /// (Not a true ISO8601DateFormatter: that one needs seconds and failed on ESPN's dates, which
    /// left start times in ESPN's Eastern time.)
    static var espn: ESPNDates { ESPNDates() }
}

struct ESPNDates {
    func date(from stamp: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: stamp) { return date }
        }
        return nil
    }
}

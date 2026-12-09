import Foundation

/// When a question is about: one reading of time words for the whole app (sports, weather,
/// holidays, TV, web search), so every part agrees. The Mac brain has the same rules in
/// timeIntent() (mac/brain.js); scripts/check-parity.js keeps the word lists identical.
///
///   past   "last night", "yesterday", "who won", "how did … do"
///   now    "right now", "live", "on now"
///   next   "next", "upcoming", "when is", "schedule": the next thing that hasn't happened yet
///   day    a day without past/next words: today (the default), tonight, tomorrow, a weekday,
///          this weekend, this week, next week
///
/// Late night: before 5 a.m., "today", "tonight" and "last night" mean the evening that just
/// ended, and "tomorrow" means the coming day (the calendar's today).
struct TimeIntent: Equatable, Sendable {
    enum Mode: String, Sendable { case past, now, next, day }

    let mode: Mode
    /// Days from the calendar's today: -1 yesterday, 0 today, 1 tomorrow; several for a weekend
    /// or a week. The first is the day to look at.
    let days: [Int]
    /// "Today", "Last night", "Tomorrow", "Friday", "This weekend"…
    let label: String
    /// A day was said ("tomorrow", "Friday"), not just today by default.
    var named = false

    var offset: Int { days.first ?? 0 }

    // parity:PAST_WORDS
    static let pastWords = ["last night", "yesterday", "last week", "who won", "did they win", "how did", "final score",
        "what was the score", "results from", "earlier today", "this morning's", "ago", "when was", "when did",
        "last time"]
    // parity:NOW_WORDS
    static let nowWords = ["right now", "live score", "live game", "playing now", "on now", "currently", "at the moment", "still going", "in progress"]
    // parity:NEXT_WORDS
    static let nextWords = ["next", "upcoming", "coming up", "when is", "when's", "when do", "when does", "when are",
        "when will", "what time is", "what time does", "what time do", "schedule", "release date", "come out",
        "comes out", "coming out", "premiere", "starts", "start time", "tip off", "tipoff", "kickoff", "kick off"]

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    private static func has(_ phrase: String, in lower: String) -> Bool {
        // Whole words: "next" must not match "nextdoor", "live" not "deliver".
        lower.range(of: #"(^|[^a-z])\#(NSRegularExpression.escapedPattern(for: phrase))($|[^a-z])"#,
                    options: .regularExpression) != nil
    }

    /// A follow-up joined to the question before it ("weather tomorrow\nwhat about the next day?"):
    /// the latest line wins when it names its own day; "the next day" / "the day after" moves one
    /// day past the earlier question's day; otherwise the earlier day carries over.
    static func read(_ question: String, now: Date = Date(), calendar: Calendar = .current) -> TimeIntent {
        if let cut = question.lastIndex(of: "\n") {
            let before = read(String(question[..<cut]), now: now, calendar: calendar)
            let latestText = String(question[question.index(after: cut)...])
            let latest = read(latestText, now: now, calendar: calendar)
            let lower = latestText.lowercased()
            if !latest.named, ["next day", "day after", "following day", "the day after that"].contains(where: { lower.contains($0) }) {
                let day = (before.days.last ?? before.offset) + 1
                return TimeIntent(mode: before.mode == .past ? .day : before.mode, days: [day],
                                  label: dayLabel(day, now: now, calendar: calendar), named: true)
            }
            if latest.named { return latest }
            return TimeIntent(mode: latest.mode == .day ? before.mode : latest.mode, days: before.days,
                              label: before.label, named: before.named)
        }
        return readLine(question, now: now, calendar: calendar)
    }

    /// "Tomorrow" for 1, else the weekday ("Thursday").
    static func dayLabel(_ offset: Int, now: Date, calendar: Calendar) -> String {
        let early = calendar.component(.hour, from: now) < 5
        if offset == (early ? 0 : 1) { return "Tomorrow" }
        if offset == (early ? -1 : 0) { return "Today" }
        let day = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        return day.formatted(.dateTime.weekday(.wide))
    }

    private static func readLine(_ question: String, now: Date, calendar: Calendar) -> TimeIntent {
        let lower = question.lowercased().replacingOccurrences(of: "’", with: "'")
        let early = calendar.component(.hour, from: now) < 5
        let todayOffset = early ? -1 : 0
        let weekday = calendar.component(.weekday, from: now) // 1 Sunday … 7 Saturday

        // A named day decides the date whatever the mode.
        var days: [Int]?
        var label: String?
        if lower.contains("day after tomorrow") {
            let day = early ? 1 : 2
            days = [day]; label = dayLabel(day, now: now, calendar: calendar)
        } else if has("last night", in: lower) {
            days = [-1]; label = "Last night"
        } else if has("yesterday", in: lower) {
            days = [-1]; label = "Yesterday"
        } else if has("tomorrow", in: lower) {
            days = [early ? 0 : 1]; label = "Tomorrow"
        } else if has("tonight", in: lower) {
            days = [todayOffset]; label = early ? "Last night" : "Tonight"
        } else if has("next week", in: lower) {
            let toMonday = (9 - weekday) % 7 == 0 ? 7 : (9 - weekday) % 7
            days = Array(toMonday..<(toMonday + 7)); label = "Next week"
        } else if lower.contains("weekend") {
            let toSaturday = (7 - weekday) % 7
            days = weekday == 1 ? [0] : [toSaturday, toSaturday + 1]; label = "This weekend"
        } else if has("this week", in: lower) || has("the week", in: lower) || lower.contains("7 day")
                    || lower.contains("seven day") {
            days = Array(0..<7); label = "This week"
        } else if let index = weekdays.firstIndex(where: { has($0, in: lower) }) {
            var ahead = (index + 1 - weekday + 7) % 7
            if ahead == 0, has("next \(weekdays[index])", in: lower) { ahead = 7 }
            if has("last \(weekdays[index])", in: lower) { ahead = ahead == 0 ? -7 : ahead - 7 }
            days = [ahead]; label = weekdays[index].capitalized
        }

        // "Tomorrow and the next day", "Friday and the day after": one more day.
        if let named = days, named.count == 1,
           ["and the next day", "and the day after", "and the following day"].contains(where: { lower.contains($0) }) {
            days = [named[0], named[0] + 1]
            label = "\(label ?? "") and \(dayLabel(named[0] + 1, now: now, calendar: calendar))"
        }
                let past = pastWords.contains { has($0, in: lower) } || (days?.first ?? 0) < 0
        let mode: Mode
        if past {
            mode = .past
        } else if nowWords.contains(where: { has($0, in: lower) }) {
            mode = .now
        } else if nextWords.contains(where: { has($0, in: lower) }) {
            mode = .next
        } else {
            mode = .day
        }
        // No day named: today (or, late at night, the evening that just ended). "Who won" with no
        // day looks at today first; sports falls back a day when nothing has finished today.
        return TimeIntent(mode: mode, days: days ?? [todayOffset], label: label ?? (early ? "Last night" : "Today"),
                          named: days != nil)
    }

    /// The first day as a date.
    func date(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: offset, to: now) ?? now
    }
}

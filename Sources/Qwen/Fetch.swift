import Foundation

/// Free feeds (ESPN, Open-Meteo) fetched through a short memory, so asking again, or a follow-up
/// that needs the same scoreboard or city, doesn't wait on the network. Only successful (200)
/// answers are kept, and each for as long as it stays true: a scoreboard for a minute, a
/// forecast for ten, a city's location for a day.
actor Fetch {
    static let shared = Fetch()

    private var kept: [URL: (data: Data, until: Date)] = [:]

    /// The body of a GET, from memory when it's fresh enough; nil if the request fails.
    static func data(_ url: URL, fresh: TimeInterval, timeout: TimeInterval = 10) async -> Data? {
        if let hit = await shared.recall(url) { return hit }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        await shared.keep(url, data, for: fresh)
        return data
    }

    private func recall(_ url: URL) -> Data? {
        guard let hit = kept[url] else { return nil }
        if hit.until < Date() {
            kept[url] = nil
            return nil
        }
        return hit.data
    }

    private func keep(_ url: URL, _ data: Data, for seconds: TimeInterval) {
        if kept.count > 120 { kept = kept.filter { $0.value.until > Date() } }
        kept[url] = (data, Date().addingTimeInterval(seconds))
    }
}

import Foundation

/// Where a Siri or Shortcuts phrase sends the person inside Forge. Every route is
/// an ordinary `forge://` link, so the app's one deep-link handler does the
/// opening and nothing here can reach past it.
public enum SiriRoute: Equatable, Sendable {
    /// Adds a glass of water and shows Hydration.
    case logWater
    /// Opens Train on today's plan. It does not start the session: starting
    /// goes through the warm-up and the person's own tap.
    case openTodaysWorkout
    /// Opens Sleep on tonight.
    case openTonight
    /// Opens ARIA with the person's question as the first line.
    case askARIA(String)

    /// The longest question carried in a link.
    public static let maxQuestionLength = 500

    public var url: URL {
        switch self {
        case .logWater:
            return URL(string: "forge://hydration/log")!
        case .openTodaysWorkout:
            return URL(string: "forge://workout")!
        case .openTonight:
            return URL(string: "forge://sleep/tonight")!
        case .askARIA(let question):
            let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
            var components = URLComponents()
            components.scheme = "forge"
            components.host = "aria"
            if !trimmed.isEmpty {
                components.queryItems = [URLQueryItem(name: "prompt", value: String(trimmed.prefix(Self.maxQuestionLength)))]
            }
            return components.url ?? URL(string: "forge://aria")!
        }
    }
}

/// A route a Siri or Shortcuts intent leaves for the app to pick up the next
/// time it is in front. It is read once, and a route that waited too long is
/// dropped, so an old "log water" can never fire an hour later.
public enum PendingSiriRoute {
    public static let key = "forge.siri.pendingRoute.v1"
    public static let maxAge: TimeInterval = 10 * 60
    /// Posted after a route is stored, so a running app can pick it up at once.
    public static let storedNotification = Notification.Name("forge.siri.routeStored")

    private struct Stored: Codable {
        var url: String
        var at: Date
    }

    public static func store(_ url: URL, now: Date = Date(), defaults: UserDefaults = .standard) {
        guard url.scheme?.lowercased() == "forge",
              let data = try? JSONEncoder().encode(Stored(url: url.absoluteString, at: now)) else { return }
        defaults.set(data, forKey: key)
    }

    /// The waiting route, if it is recent and a Forge link. Clears it either way.
    public static func consume(now: Date = Date(), defaults: UserDefaults = .standard) -> URL? {
        guard let data = defaults.data(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
              now.timeIntervalSince(stored.at) >= 0,
              now.timeIntervalSince(stored.at) <= maxAge,
              let url = URL(string: stored.url),
              url.scheme?.lowercased() == "forge" else { return nil }
        return url
    }
}

/// What "How ready am I?" says out loud, from the numbers the widgets already
/// share. Nil when there is nothing recent to say, so Siri never reads out a
/// gallery sample or yesterday's score as today's.
public enum SiriReadinessAnswer {
    /// A snapshot older than this is not today's picture.
    public static let maxAge: TimeInterval = 18 * 3600

    public static func line(snapshot: HomeWidgetSnapshot?, now: Date = Date()) -> String? {
        guard let snapshot,
              snapshot.readiness > 0,
              snapshot.readinessLabel != "—",
              !snapshot.readinessLabel.isEmpty,
              now.timeIntervalSince(snapshot.updatedAt) <= maxAge else { return nil }
        var line = "Your readiness is \(snapshot.readiness), \(snapshot.readinessLabel)."
        if snapshot.sleepHours.isFinite, snapshot.sleepHours > 0 {
            let minutes = Int((snapshot.sleepHours * 60).rounded())
            line += " Last night you slept \(minutes / 60) hours \(minutes % 60) minutes."
        }
        return line
    }
}

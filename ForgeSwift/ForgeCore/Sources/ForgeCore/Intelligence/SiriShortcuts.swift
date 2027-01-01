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

    /// One encoder, one decoder, one lock. Store and consume used to allocate
    /// a fresh coder on every call, and two pickup paths could both read the
    /// same payload before either cleared it.
    private static let lock = NSLock()
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()
    private static let ioQueue = DispatchQueue(label: "forge.siri.pendingRoute", qos: .userInitiated)

    /// The four `forge://` links a Siri phrase may leave. Anything else,
    /// including `forge://wake` and cycle sharing, is dropped on consume.
    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "forge",
              url.user == nil,
              url.password == nil,
              url.fragment == nil else { return false }
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        let allowedPath: Bool
        switch host {
        case "hydration":
            allowedPath = path == "/log" || path == "/log/"
        case "workout":
            allowedPath = path.isEmpty || path == "/"
        case "sleep":
            allowedPath = path == "/tonight" || path == "/tonight/"
        case "aria":
            allowedPath = path.isEmpty || path == "/"
        default:
            allowedPath = false
        }
        guard allowedPath else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if items.isEmpty {
            return url.query == nil || url.query?.isEmpty == true
        }
        guard items.count == 1,
              items[0].name == "prompt",
              let value = items[0].value,
              value.count <= SiriRoute.maxQuestionLength else { return false }
        return true
    }

    public static func store(_ url: URL, now: Date = Date(), defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        guard isAllowed(url) else { return }
        guard let data = try? encoder.encode(Stored(url: url.absoluteString, at: now)) else { return }
        defaults.set(data, forKey: key)
    }

    /// Drop a waiting route without delivering it. Sign-out uses this so the
    /// next account cannot inherit the previous person's Siri hand-off.
    public static func clear(defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: key)
    }

    /// The waiting route, if it is recent and one of the four Siri links.
    /// Clears it either way. Read and clear run under the same lock as `store`.
    public static func consume(now: Date = Date(), defaults: UserDefaults = .standard) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return consumeLocked(now: now, defaults: defaults)
    }

    /// Drop expired, future-dated, corrupt, or disallowed pending data.
    /// Does not return a route and does not execute anything.
    public static func purgeExpiredOrCorrupt(now: Date = Date(), defaults: UserDefaults = .standard) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: key) else { return }
        guard let stored = try? decoder.decode(Stored.self, from: data),
              now.timeIntervalSince(stored.at) >= 0,
              now.timeIntervalSince(stored.at) <= maxAge,
              let url = URL(string: stored.url),
              isAllowed(url) else {
            defaults.removeObject(forKey: key)
            return
        }
    }

    /// Caller must hold `lock`.
    private static func consumeLocked(now: Date, defaults: UserDefaults) -> URL? {
        guard let data = defaults.data(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        guard let stored = try? decoder.decode(Stored.self, from: data),
              now.timeIntervalSince(stored.at) >= 0,
              now.timeIntervalSince(stored.at) <= maxAge,
              let url = URL(string: stored.url),
              isAllowed(url) else { return nil }
        return url
    }

    /// Same read as `consume`, hopped off the caller's thread so launch and
    /// activation never wait on UserDefaults or JSON decode.
    public static func consumeOffMain(now: Date = Date(), defaults: UserDefaults = .standard) async -> URL? {
        let box = DefaultsBox(defaults)
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: consume(now: now, defaults: box.value))
            }
        }
    }

    /// True when `consumeOffMain` ran its UserDefaults read off the main thread.
    /// Launch tests use this; the pickup itself does not branch on it.
    static func consumeOffMainReportingThread(
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) async -> (url: URL?, ranOnMainThread: Bool) {
        let box = DefaultsBox(defaults)
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                let ranOnMain = Thread.isMainThread
                continuation.resume(returning: (consume(now: now, defaults: box.value), ranOnMain))
            }
        }
    }
}

/// UserDefaults is thread-safe and not Sendable. The hop off main needs a box.
private final class DefaultsBox: @unchecked Sendable {
    let value: UserDefaults
    init(_ value: UserDefaults) { self.value = value }
}

private final class OptionalDefaultsBox: @unchecked Sendable {
    let value: UserDefaults?
    init(_ value: UserDefaults?) { self.value = value }
}

/// What "How ready am I?" says out loud, from the numbers the widgets already
/// share. Nil when there is nothing recent to say, so Siri never reads out a
/// gallery sample or yesterday's score as today's.
public enum SiriReadinessAnswer {
    /// A snapshot older than this is not today's picture.
    public static let maxAge: TimeInterval = 18 * 3600

    /// The four fields the spoken line needs. Decoding the full widget
    /// snapshot pulls hydration, cycle, and plan strings Siri never says.
    private struct SnapshotSlice: Decodable {
        var readiness: Int
        var readinessLabel: String
        var sleepHours: Double
        var updatedAt: Date
    }

    private static let lock = NSLock()
    private static let decoder = JSONDecoder()
    private static let ioQueue = DispatchQueue(label: "forge.siri.readiness", qos: .userInitiated)

    public static func line(
        snapshot: HomeWidgetSnapshot?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        guard let snapshot else { return nil }
        let age = now.timeIntervalSince(snapshot.updatedAt)
        // A clock that jumped backward is not a reading we will speak.
        guard age >= 0 else { return nil }
        // Same day boundary the widgets use: yesterday's 84 is not today's.
        let today = snapshot.asOf(now, calendar: calendar)
        guard today.readiness > 0,
              today.readinessLabel != "—",
              !today.readinessLabel.isEmpty,
              age <= maxAge else { return nil }
        var line = "Your readiness is \(today.readiness), \(today.readinessLabel)."
        if today.sleepHours.isFinite, today.sleepHours > 0 {
            let minutes = Int((today.sleepHours * 60).rounded())
            line += " Last night you slept \(minutes / 60) hours \(minutes % 60) minutes."
        }
        return line
    }

    /// App Group read of the spoken fields. A missing save is nil — never
    /// `HomeWidgetSnapshot.preview`, which is the gallery sample.
    public static func loadSnapshot(
        defaults: UserDefaults? = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID)
    ) -> HomeWidgetSnapshot? {
        guard let defaults,
              let data = defaults.data(forKey: HomeWidgetSnapshotStore.key) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let slice = try? decoder.decode(SnapshotSlice.self, from: data) else { return nil }
        return HomeWidgetSnapshot(
            readiness: slice.readiness,
            readinessLabel: slice.readinessLabel,
            sleepHours: slice.sleepHours,
            updatedAt: slice.updatedAt
        )
    }

    public static func spokenLine(
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults? = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID)
    ) -> String? {
        line(snapshot: loadSnapshot(defaults: defaults), now: now, calendar: calendar)
    }

    /// Snapshot read and decode on a background queue. The intent's
    /// `perform()` awaits this and does no HealthKit or network work.
    public static func spokenLineOffMain(
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults? = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID)
    ) async -> String? {
        let box = OptionalDefaultsBox(defaults)
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: spokenLine(now: now, calendar: calendar, defaults: box.value))
            }
        }
    }

    static func spokenLineOffMainReportingThread(
        now: Date = Date(),
        defaults: UserDefaults? = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID)
    ) async -> (line: String?, ranOnMainThread: Bool) {
        let box = OptionalDefaultsBox(defaults)
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                let ranOnMain = Thread.isMainThread
                continuation.resume(returning: (spokenLine(now: now, defaults: box.value), ranOnMain))
            }
        }
    }
}

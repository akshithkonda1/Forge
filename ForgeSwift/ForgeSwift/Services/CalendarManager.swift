import Foundation
import EventKit
import CoreLocation
import Combine
import ForgeCore

/// Apple Calendar — so ARIA knows your time, not just your HRV.
/// Like HealthKit, it's optional and on-device. ARIA only sees a summary
/// of **this calendar week** (busy windows and classified kinds) plus a
/// 21-day headline horizon and 90-day travel window — never titles,
/// attendees, or notes.
///
/// Simulator Test-Ready loads the same `FakeCalendarPack` in memory so
/// ARIA can be assessed against a real week — no EventKit, no Calendar
/// permission, no Apple Calendar launch (`0x8BADF00D`). A physical phone
/// may write that year onto a Forge-owned calendar. Never onto the
/// user's personal calendars.
@MainActor
final class CalendarManager: ObservableObject {
    static let shared = CalendarManager()

    static let writesToPersonalCalendars = FakeCalendarPack.writesToPersonalCalendars

    /// Built on first EventKit use, not in `init`. Home's header observes
    /// `shared` only for `lastSeedError`, so an eager store put
    /// `EKEventStore.init` (about 25 samples) inside the first Home render
    /// on the main thread.
    private lazy var store = EKEventStore()
    /// Last Test-Ready pack applied (EventKit year on a physical phone,
    /// in-memory week on Simulator). Persisted so a matching session seed
    /// does not rewrite.
    var installedTestReadySeed: Int? {
        get {
            TestReadyLaunchPolicy.storedSeed(
                .standard,
                key: TestReadyLaunchPolicy.calendarInstalledSeedKey
            )
        }
        set {
            TestReadyLaunchPolicy.storeSeed(
                newValue,
                defaults: .standard,
                key: TestReadyLaunchPolicy.calendarInstalledSeedKey
            )
        }
    }

    @Published var isAuthorized = false
    @Published var authorizationErrorMessage: String?
    /// Why a Test-Ready year write failed. Nil when ingest is healthy.
    @Published var lastSeedError: String?

    @Published var upcomingEvents: [EKEvent] = []
    @Published var busyWindowsToday: Int = 0
    @Published var weekBusyWindows: Int = 0
    @Published var classifiedKinds: [FakeCalendarEvent.Kind] = []
    /// This week's Test-Ready kinds/busy, applied before EventKit finishes a year write.
    @Published var memoryWeekContext: FakeCalendarWeekContext?
    /// Headline events in the next 21 days — kind + days-until, never titles.
    @Published var horizonTags: [String] = []
    /// Sorted lifestyle assets (weddings, trips, flights, lifestyle events).
    /// Titles/places stay here on-device; ARIA only sees structured kind + when.
    @Published var lifestyleAssets: [LifestyleAsset] = []
    private var yearWriteTask: Task<Void, Never>?

    var displayedWeekContext: FakeCalendarWeekContext? {
        FakeCalendarPack.mergeWeekContexts(
            eventKit: eventKitWeekContext,
            memory: memoryWeekContext
        )
    }

    var calendarTags: [String] {
        FakeCalendarPack.sanitizeTags(
            (displayedWeekContext?.ingestTags ?? [])
                + horizonTags
                + LifestyleAssetIndex.ingestTags(from: lifestyleAssets)
        )
    }

    private var eventKitWeekContext: FakeCalendarWeekContext? {
        guard !upcomingEvents.isEmpty
            || busyWindowsToday > 0
            || weekBusyWindows > 0
            || !classifiedKinds.isEmpty else { return nil }
        let cal = Calendar.current
        let window = FakeCalendarPack.weekWindow(containing: Date(), calendar: cal)
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? Date()
        let todayEvents = upcomingEvents.filter { $0.startDate < tomorrow && $0.endDate > today }
        let todayKinds = todayEvents.compactMap { event -> FakeCalendarEvent.Kind? in
            FakeCalendarPack.kind(fromNotes: event.notes)
                ?? FakeCalendarPack.kind(fromURL: event.url)
        }
        return FakeCalendarWeekContext(
            weekStart: window.start,
            weekEnd: window.end,
            todayBusy: busyWindowsToday,
            weekBusy: weekBusyWindows,
            morningBusy: todayEvents.contains {
                !$0.isAllDay && cal.component(.hour, from: $0.startDate) < 12
            },
            eveningBusy: todayEvents.contains {
                !$0.isAllDay && cal.component(.hour, from: $0.startDate) >= 18
            },
            allDayBusy: todayEvents.contains { $0.isAllDay },
            kinds: classifiedKinds,
            todayKinds: Array(Set(todayKinds)).sorted()
        )
    }

    static func describeAccess(_ status: EKAuthorizationStatus) -> String {
        switch status {
        case .fullAccess:
            return "full access"
        case .writeOnly:
            return "write-only — Forge needs read access too"
        case .denied:
            return "denied. Enable Calendars in Settings → Privacy → Calendars"
        case .restricted:
            return "restricted by Screen Time or a configuration profile"
        case .notDetermined:
            return "not asked yet"
        @unknown default:
            return "unknown (\(status.rawValue))"
        }
    }

    /// True when EventKit reports full calendar read access.
    /// `.authorized` was renamed to `.fullAccess` and is deprecated on iOS 17+.
    static func hasReadAccess(_ status: EKAuthorizationStatus) -> Bool {
        status == .fullAccess
    }

    func authorizationStatus() -> EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    func requestAccess() async throws {
        let status = authorizationStatus()
        if Self.hasReadAccess(status) {
            isAuthorized = true
            authorizationErrorMessage = nil
            return
        }
        switch status {
        case .denied, .restricted:
            isAuthorized = false
            authorizationErrorMessage = LifeIngestError.skipped(
                doing: "Calendar ingest",
                because: Self.describeAccess(status)
            )
            throw CalendarError.denied
        case .fullAccess:
            isAuthorized = true
            return
        case .writeOnly, .notDetermined:
            break
        @unknown default:
            break
        }
        let granted = try await requestFullAccessOnMain()
        isAuthorized = granted
        if !granted {
            authorizationErrorMessage = LifeIngestError.skipped(
                doing: "Calendar ingest",
                because: Self.describeAccess(authorizationStatus())
            )
            throw CalendarError.denied
        }
        authorizationErrorMessage = nil
    }

    /// Completion API on the main actor so iOS 26/27 EventKit presents the
    /// system sheet instead of aborting from a cooperative thread.
    private func requestFullAccessOnMain() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            store.requestFullAccessToEvents { granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    /// Seed the Forge test calendar when allowed, then refresh this week's tags.
    /// Simulator Test-Ready loads the pack in memory — no EventKit, no
    /// Calendar permission — so ARIA still sees this week's kinds and busy
    /// windows. Home never waits on an EventKit year write.
    func ingestUpcomingIfAuthorized() async {
        if usesMemoryCalendar {
            lastSeedError = nil
            isAuthorized = true
            _ = await seedTestReadyCalendarIfNeeded()
            return
        }
        let status = authorizationStatus()
        guard Self.hasReadAccess(status) else { return }
        isAuthorized = true
        lastSeedError = nil
        await fetchThisWeek()
        await refreshLifestyleAssets()
        if TestReadyLaunchPolicy.homeWaitsForCalendarYearWrite {
            _ = await seedTestReadyCalendarIfNeeded()
            await fetchThisWeek()
            await refreshLifestyleAssets()
            return
        }
        Task { await self.seedTestReadyCalendarIfNeeded() }
    }

    /// Simulator Test-Ready calendar: in-memory pack, never EventKit.
    var usesMemoryCalendar: Bool {
        TestReadyLaunchPolicy.skipsSimulatorEventKit(
            testReady: AriaService.shouldUseTestReadyDummy,
            isSimulator: TestReadyLaunchPolicy.isRunningOnSimulator
        )
    }

    @discardableResult
    func seedTestReadyCalendarIfNeeded() async -> Bool {
        let memory = FakeCalendarPack.shouldApplyMemoryPack(
            debugBuild: ForgeAuthPolicy.isDebugBuild,
            testReady: AriaService.shouldUseTestReadyDummy,
            isSimulator: TestReadyLaunchPolicy.isRunningOnSimulator,
            isRunningTests: FakeCalendarPack.isRunningUnitTests
        )
        let eventKit = FakeCalendarPack.shouldSeed(
            debugBuild: ForgeAuthPolicy.isDebugBuild,
            testReady: AriaService.shouldUseTestReadyDummy,
            calendarAuthorized: isAuthorized
                || Self.hasReadAccess(authorizationStatus()),
            isRunningTests: FakeCalendarPack.isRunningUnitTests
        )
        guard memory || eventKit else { return false }
        let seed = AppStore.testReadySessionSeed
        if !TestReadyLaunchPolicy.shouldRewrite(
            installedSeed: installedTestReadySeed,
            sessionSeed: seed
        ), memoryWeekContext != nil {
            return false
        }
        if yearWriteTask != nil { return true }
        // Real global queue — not Task.detached. Detached work still landed on
        // the main pthread in launch-stability prep_wedge sample 3 (2.22s busy
        // with UISheet layout) after AlarmKit was already off the critical path.
        let pack = await TestReadyLaunchPolicy.generateOffMainActor {
            FakeCalendarPack.generate(seed: seed)
        }
        memoryWeekContext = FakeCalendarPack.weekContext(from: pack)
        horizonTags = FakeCalendarPack.horizonTags(events: pack.events)
        lifestyleAssets = LifestyleAssetIndex.workingSet(from: pack)
        lastSeedError = nil
        if memory { isAuthorized = true }
        guard eventKit, TestReadyLaunchPolicy.shouldWriteEventKitYear(
            isSimulator: TestReadyLaunchPolicy.isRunningOnSimulator
        ) else {
            installedTestReadySeed = seed
            return true
        }
        if TestReadyLaunchPolicy.homeWaitsForCalendarYearWrite {
            await writeTestReadyYear(pack: pack, seed: seed)
            return true
        }
        yearWriteTask = Task { [weak self] in
            await self?.writeTestReadyYear(pack: pack, seed: seed)
            self?.yearWriteTask = nil
        }
        return true
    }

    private func writeTestReadyYear(pack: FakeCalendarPack, seed: Int) async {
        do {
            try await replaceTestReadyEvents(pack)
            store.reset()
            installedTestReadySeed = seed
            lastSeedError = nil
            await fetchThisWeek()
        } catch {
            lastSeedError = LifeIngestError.explain(
                error,
                doing: "Couldn't write the Forge test calendar"
            )
        }
    }

    func fetchUpcoming(days: Int = 7) async {
        await fetchRange(from: Date(), days: days)
    }

    func fetchThisWeek() async {
        let cal = Calendar.current
        let window = FakeCalendarPack.weekWindow(containing: Date(), calendar: cal)
        await fetchRange(start: window.start, end: window.end)
    }

    /// Classify this week, 21-day headlines, and 90-day travel from EventKit.
    func refreshLifestyleAssets() async {
        if usesMemoryCalendar { return }
        guard isAuthorized || Self.hasReadAccess(authorizationStatus()) else { return }
        let cal = Calendar.current
        let now = Date()
        let week = FakeCalendarPack.weekWindow(containing: now, calendar: cal)
        let horizonEnd = cal.date(
            byAdding: .day,
            value: LifestyleAssetIndex.ingestHorizonDays,
            to: cal.startOfDay(for: now)
        ) ?? week.end
        let end = max(week.end, horizonEnd)
        let calendars = store.calendars(for: .event)
        let predicate = store.predicateForEvents(withStart: week.start, end: end, calendars: calendars)
        let events = store.events(matching: predicate).filter {
            $0.status != .canceled && $0.availability != .free
        }
        lifestyleAssets = LifestyleAssetIndex.sort(events.compactMap { event in
            LifestyleAssetIndex.fromCalendarFields(
                title: event.title,
                placeName: event.location,
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                notes: event.notes,
                url: event.url,
                source: .eventKit
            )
        }.filter { LifestyleAssetIndex.isInWorkingSet($0) })
        horizonTags = LifestyleAssetIndex.ingestTags(from: lifestyleAssets)
    }

    private func fetchRange(from start: Date, days: Int) async {
        let end = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start
        await fetchRange(start: start, end: end)
    }

    private func fetchRange(start: Date, end: Date) async {
        guard isAuthorized || Self.hasReadAccess(authorizationStatus()) else { return }
        if usesMemoryCalendar { return }
        let calendars = store.calendars(for: .event)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let events = store.events(matching: predicate)
        // Keep busy (and default/unsupported availability). Drop free + canceled.
        // All-day stays: a wedding Saturday still occupies the day.
        // `.none` is a normal personal event, not a missing invite — keep it.
        let filtered = events.filter { $0.status != .canceled && $0.availability != .free }
        let kinds = filtered.compactMap { event -> FakeCalendarEvent.Kind? in
            FakeCalendarPack.kind(fromNotes: event.notes)
                ?? FakeCalendarPack.kind(fromURL: event.url)
                ?? LifestyleAssetIndex.classify(title: event.title ?? "", notes: event.notes)
        }
        upcomingEvents = filtered.sorted { $0.startDate < $1.startDate }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? Date()
        busyWindowsToday = filtered.filter { $0.startDate < tomorrow && $0.endDate > today }.count
        weekBusyWindows = filtered.count
        classifiedKinds = Array(Set(kinds)).sorted()
    }

    /// Writes only onto `FakeCalendarPack.calendarTitle`. Aborts rather than
    /// falling through to the user's default calendar. The year write runs on
    /// a dedicated EventKit store off the main actor unless tests flip the
    /// lock — Home must stay interactive while hundreds of events commit.
    func replaceTestReadyEvents(_ pack: FakeCalendarPack) async throws {
        do {
            if TestReadyLaunchPolicy.calendarYearWriteRunsOnMainActor {
                try ForgeTestCalendarSeeder.replace(pack: pack, store: store)
                return
            }
            try await Task.detached(priority: .utility) {
                try ForgeTestCalendarSeeder.replace(pack: pack, store: EKEventStore())
            }.value
        } catch let error as ForgeTestCalendarSeeder.Failure {
            throw Self.mapSeederFailure(error)
        }
    }

    enum CalendarError: Error, LocalizedError {
        case denied
        case noWritableSource
        case writeFailed(String)
        var errorDescription: String? {
            switch self {
            case .denied:
                return "Calendar access was not granted. You can enable it in Settings → Privacy → Calendars."
            case .noWritableSource:
                return "Couldn't create a Forge test calendar because this iPhone has no writable EventKit source (no local or CalDAV account)."
            case .writeFailed(let reason):
                return reason
            }
        }
    }

    private static func mapSeederFailure(_ error: ForgeTestCalendarSeeder.Failure) -> CalendarError {
        switch error {
        case .noWritableSource:
            return .noWritableSource
        case .writeFailed(let reason):
            return .writeFailed(reason)
        }
    }
}

/// Dedicated EventKit store, not MainActor. Home stays interactive while a
/// year of Forge test events commit. Never writes the user's default calendar.
enum ForgeTestCalendarSeeder: Sendable {
    enum Failure: Error, Sendable, LocalizedError {
        case noWritableSource
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noWritableSource:
                return "Couldn't create a Forge test calendar because this iPhone has no writable EventKit source (no local or CalDAV account)."
            case .writeFailed(let reason):
                return reason
            }
        }
    }

    static func replace(pack: FakeCalendarPack, store: EKEventStore) throws {
        let calendar = try forgeTestCalendar(in: store)
        let now = Date()
        let from = Calendar.current.date(byAdding: .day, value: -14, to: now) ?? now
        let to = Calendar.current.date(
            byAdding: .day,
            value: FakeCalendarPack.horizonDays + 14,
            to: now
        ) ?? now
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [calendar])
        for (index, event) in store.events(matching: predicate).enumerated()
            where FakeCalendarPack.isForgeTestEvent(notes: event.notes, url: event.url) {
            do {
                try store.remove(event, span: .thisEvent, commit: false)
            } catch {
                throw Failure.writeFailed(
                    LifeIngestError.explain(error, doing: "Couldn't remove a previous Forge test event")
                )
            }
            if index % 32 == 31 {
                do {
                    try store.commit()
                } catch {
                    throw Failure.writeFailed(
                        LifeIngestError.explain(error, doing: "Couldn't commit Forge test-event cleanup")
                    )
                }
            }
        }
        for (index, item) in pack.events.enumerated() {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = item.title
            event.startDate = item.start
            event.endDate = item.end
            event.isAllDay = item.isAllDay
            event.notes = item.notesMarker
            event.url = item.eventURL
            event.availability = .busy
            if !item.placeName.isEmpty {
                event.location = item.placeName
                let pin = EKStructuredLocation(title: item.placeName)
                pin.geoLocation = CLLocation(latitude: item.latitude, longitude: item.longitude)
                event.structuredLocation = pin
            }
            do {
                try store.save(event, span: .thisEvent, commit: false)
            } catch {
                throw Failure.writeFailed(
                    LifeIngestError.explain(error, doing: "Couldn't save Forge test event \(index + 1)")
                )
            }
            if index % 24 == 23 {
                do {
                    try store.commit()
                } catch {
                    throw Failure.writeFailed(
                        LifeIngestError.explain(error, doing: "Couldn't commit Forge test calendar batch")
                    )
                }
            }
        }
        do {
            try store.commit()
        } catch {
            throw Failure.writeFailed(
                LifeIngestError.explain(error, doing: "Couldn't finish the Forge test calendar")
            )
        }
    }

    private static func forgeTestCalendar(in store: EKEventStore) throws -> EKCalendar {
        if let existing = store.calendars(for: .event).first(where: { $0.title == FakeCalendarPack.calendarTitle }) {
            return existing
        }
        guard let source = preferredSource(in: store) else {
            throw Failure.noWritableSource
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = FakeCalendarPack.calendarTitle
        calendar.source = source
        calendar.cgColor = CGColor(srgbRed: 0.15, green: 0.65, blue: 0.72, alpha: 1)
        do {
            try store.saveCalendar(calendar, commit: true)
        } catch {
            throw Failure.writeFailed(
                LifeIngestError.explain(error, doing: "Couldn't create the Forge test calendar")
            )
        }
        return calendar
    }

    /// A source we can attach a *new* Forge calendar to. Never returns the
    /// user's default calendar itself — only its source, as a last resort.
    private static func preferredSource(in store: EKEventStore) -> EKSource? {
        if let local = store.sources.first(where: { $0.sourceType == .local }) {
            return local
        }
        if let calDAV = store.sources.first(where: { $0.sourceType == .calDAV }) {
            return calDAV
        }
        return store.defaultCalendarForNewEvents?.source
    }
}

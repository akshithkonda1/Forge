import Foundation

/// Deterministic Test-Ready Health stream.
///
/// Same idea as SimRunner's 30-day persona. Days are causal: sleep debt, load, and a short illness arc change the next morning. Local rules only: sleep stages, HRV, resting HR,
/// steps, calories, water, and a few sessions. On the iOS 27 simulator the
/// app writes this into HealthKit when the process session seed changes, then
/// reads it back through the normal HealthKit path. A new Simulator launch
/// mints a new pack; Home does not wait on the rewrite. Never sent to AWS.
/// Never written on a physical phone.
public struct FakeHealthWorkout: Sendable, Equatable {
    public var name: String
    public var type: ForgeWorkoutType
    public var durationMinutes: Int
    public var intensity: String
    public var volume: Int

    public init(
        name: String,
        type: ForgeWorkoutType,
        durationMinutes: Int,
        intensity: String,
        volume: Int
    ) {
        self.name = name
        self.type = type
        self.durationMinutes = durationMinutes
        self.intensity = intensity
        self.volume = volume
    }
}

/// Somewhere the person was, and for how long.
///
/// Coordinates are synthetic and jittered around a single arbitrary anchor —
/// they exist so map surfaces and "where do you usually eat" questions have
/// something shaped like real history to read, not so the location is
/// meaningful. Nothing here describes a real place or a real person.
public struct FakeLifestyleMarker: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case home, work, gym, restaurant, cafe, bar, park, market, travel
    }

    public var kind: Kind
    public var name: String
    public var arrival: Date
    public var minutes: Int
    public var latitude: Double
    public var longitude: Double

    public init(
        kind: Kind,
        name: String,
        arrival: Date,
        minutes: Int,
        latitude: Double,
        longitude: Double
    ) {
        self.kind = kind
        self.name = name
        self.arrival = arrival
        self.minutes = minutes
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// An evening that had something in it.
///
/// These are not decoration. A social event is generated *before* the night it
/// precedes and then drives that night's onset, duration and next-morning HRV,
/// so the biometrics and the calendar tell the same story. A late dinner with
/// four drinks that left sleep untouched would be worse than having no social
/// data at all: ARIA would learn to say things the numbers contradict.
public struct FakeSocialEvent: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case dinnerOut, drinks, party, familyTime, workEvent, dateNight, travelDay
    }

    public var kind: Kind
    public var title: String
    public var start: Date
    public var minutes: Int
    public var drinks: Int
    /// Ran past midnight. The single biggest driver of the night that follows.
    public var ranLate: Bool

    public init(
        kind: Kind,
        title: String,
        start: Date,
        minutes: Int,
        drinks: Int,
        ranLate: Bool
    ) {
        self.kind = kind
        self.title = title
        self.start = start
        self.minutes = minutes
        self.drinks = drinks
        self.ranLate = ranLate
    }
}

public struct FakeHealthDay: Sendable, Equatable {
    public var dayStart: Date
    public var isoDate: String
    public var night: SleepNight
    public var sleepScore: Int
    public var hrvMs: Int
    public var restingHR: Int
    public var steps: Int
    public var activeCalories: Int
    public var hydrationMl: Double
    public var workout: FakeHealthWorkout?
    /// Where the day was spent, in order.
    public var markers: [FakeLifestyleMarker]
    /// What was on the evening that precedes this day's night. Usually empty.
    public var social: [FakeSocialEvent]
    /// How the morning felt — a word ARIA can say without citing a sensor.
    public var felt: String
    /// One human sentence that ties the evening, the night, and the body together.
    public var storyLine: String
    /// Cycle overlay for this calendar day — flow, BBT, OPK, mucus, pain.
    public var cycle: FakeCycleDayFacts?
    /// Logged / Watch-adjacent body temperature in °F.
    public var bodyTemperatureF: Double
    /// Optional daytime nap — 20–50 min in the 12–16 window. Teaches the
    /// distinction between "time asleep" and "main sleep" for phase/debt.
    public var nap: SleepNight?
    /// One long mid-night wake (20–45 min) that fragments the night into two
    /// bouts — the realistic failure case for debt/phase that a continuous
    /// loop would never produce.
    public var isFragmented: Bool
    /// Extra `awake` minutes that are watch-off-wrist, not real wake. The
    /// debt and phase helpers must learn to discount this, not treat it as
    /// fragmentation.
    public var watchOffInflatedMinutes: Int
    /// Circadian-predicted energy at habitual wake (0…1), for felt-vs-energy
    /// calibration. Nil when there aren't enough nights to place a phase.
    public var predictedEnergyAtWake: Double?
    /// Felt category mapped to a numeric anchor so `felt - predicted` drift is
    /// computable without a model call.
    public var feltEnergyAnchor: Double

    public init(
        dayStart: Date,
        isoDate: String,
        night: SleepNight,
        sleepScore: Int,
        hrvMs: Int,
        restingHR: Int,
        steps: Int,
        activeCalories: Int,
        hydrationMl: Double,
        workout: FakeHealthWorkout?,
        markers: [FakeLifestyleMarker] = [],
        social: [FakeSocialEvent] = [],
        felt: String = "steady",
        storyLine: String = "",
        cycle: FakeCycleDayFacts? = nil,
        bodyTemperatureF: Double = 98.2,
        nap: SleepNight? = nil,
        isFragmented: Bool = false,
        watchOffInflatedMinutes: Int = 0,
        predictedEnergyAtWake: Double? = nil,
        feltEnergyAnchor: Double = 0.52
    ) {
        self.dayStart = dayStart
        self.isoDate = isoDate
        self.night = night
        self.sleepScore = sleepScore
        self.hrvMs = hrvMs
        self.restingHR = restingHR
        self.steps = steps
        self.activeCalories = activeCalories
        self.hydrationMl = hydrationMl
        self.workout = workout
        self.markers = markers
        self.social = social
        self.felt = felt
        self.storyLine = storyLine
        self.cycle = cycle
        self.bodyTemperatureF = bodyTemperatureF
        self.nap = nap
        self.isFragmented = isFragmented
        self.watchOffInflatedMinutes = watchOffInflatedMinutes
        self.predictedEnergyAtWake = predictedEnergyAtWake
        self.feltEnergyAnchor = feltEnergyAnchor
    }
}

public struct FakeHealthPack: Sendable, Equatable {
    public static let dayCount = 30
    public static let defaultSeed = 0xF0A6E

    /// Newest night first — same order the iOS `sleepData` array uses.
    public var days: [FakeHealthDay]
    public var generatedAt: Date
    public var seed: Int

    /// Which synthetic persona this pack was built from — lets ARIA see a different human each launch.
    public var personaLabel: String = "balanced"

    /// Personas the generator can actually embody — not just label.
    /// Roughly one launch in three, the generator blends two of these into a
    /// hybrid ("stressed×nightOwl") instead of picking one, so the shelf of
    /// humans keeps growing past the curated catalog and no two logins meet
    /// the same body.
    public static let personaLabels = [
        "balanced", "athlete", "stressed", "nightOwl", "lightSleeper", "highEnergy",
        "marathoner", "powerlifter", "newParent", "shiftWorker", "weekendWarrior",
        "earlyBird", "deskJockey", "yogi", "insomniac", "trailRunner", "socialite",
        "recovering",
    ]

    public init(days: [FakeHealthDay], generatedAt: Date, seed: Int, personaLabel: String = "balanced") {
        self.days = days
        self.generatedAt = generatedAt
        self.seed = seed
        self.personaLabel = personaLabel
    }

    public var today: FakeHealthDay? { days.first }

    /// Facts for the Apple Health knowledge folder when a Test-Ready pack lands.
    /// Titles and places never belong here — numbers and persona label only.
    public func knowledgeFacts(source: String = "test-ready-pack") -> [AriaKnowledgeFact] {
        var facts: [AriaKnowledgeFact] = []
        facts.append(AriaKnowledgeFact(
            category: .appleHealth,
            kind: "persona",
            summary: "Test-Ready Health persona: \(personaLabel).",
            source: source
        ))
        guard let today else { return facts }
        let sleepHours = today.night.totalMinutes / 60
        if sleepHours > 0 {
            facts.append(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "sleep",
                summary: String(format: "Last night: %.1f hours of sleep.", sleepHours),
                source: source
            ))
        }
        if today.steps > 0 {
            facts.append(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "steps",
                summary: "Steps today: \(today.steps).",
                source: source
            ))
        }
        if today.hrvMs > 0 {
            facts.append(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "hrv",
                summary: "HRV today: \(today.hrvMs) ms.",
                source: source
            ))
        }
        if let workout = today.workout {
            facts.append(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "workout",
                summary: "Recent session: \(workout.name) (\(workout.durationMinutes) min).",
                source: source
            ))
        }
        return facts
    }

    public var readinessInputs: ReadinessInputs {
        guard let today else { return ReadinessInputs() }
        let baselineHRV = days.prefix(7).map(\.hrvMs).reduce(0, +) / max(1, min(7, days.count))
        let baselineRHR = days.prefix(7).map(\.restingHR).reduce(0, +) / max(1, min(7, days.count))
        return ReadinessInputs(
            hrvMs: Double(today.hrvMs),
            hrvBaselineMs: Double(baselineHRV),
            restingHR: Double(today.restingHR),
            restingHRBaseline: Double(baselineRHR),
            sleepMinutes: today.night.totalMinutes,
            sleepNeedMinutes: 8 * 60,
            deepSleepMinutes: today.night.deepMinutes,
            remSleepMinutes: today.night.remMinutes,
            yesterdayStrain: today.workout == nil ? 0.25 : 0.55
        )
    }

    /// Simulator Test-Ready path: write the pack into HealthKit after the
    /// user connects Apple Health (first integration), then again only when
    /// the day's session seed changes. Never before Connect. Never on a
    /// physical phone. Never on the Home wait path.
    public static func shouldSeedHealthKit(
        debugBuild: Bool,
        testReady: Bool,
        isSimulator: Bool,
        healthAuthorized: Bool
    ) -> Bool {
        debugBuild && testReady && isSimulator && healthAuthorized
    }

    /// In-memory fallback when HealthKit cannot be written (Device Hub on a
    /// real phone with an empty store). Real HealthKit samples always win.
    public static func shouldInstall(
        debugBuild: Bool,
        testReady: Bool,
        hasRealHealthSignal: Bool
    ) -> Bool {
        debugBuild && testReady && !hasRealHealthSignal
    }

    private static func dynamicSeed(now: Date) -> Int {
        let t = Int(now.timeIntervalSince1970 * 1000) ^ Int.random(in: 0...Int.max)
        let u = UUID().uuidString.hashValue ^ Int(ProcessInfo.processInfo.processIdentifier)
        let mixed = t ^ u ^ Int.random(in: 1...1_000_000)
        return mixed == 0 ? 1 : mixed
    }

    public static func generate(
        now: Date = Date(),
        calendar: Calendar = .current,
        days: Int = dayCount,
        seed: Int? = nil,
        persona: String? = nil
    ) -> FakeHealthPack {
        let effectiveSeed = seed ?? dynamicSeed(now: now)
        var rng = SplitMix64(seed: UInt64(truncatingIfNeeded: effectiveSeed))
        let count = max(7, days)
        let todayStart = calendar.startOfDay(for: now)
        let plan = DayPlan(count: count, rng: &rng)
        // Persona is a real human shape, not a sticker. An explicit pin is
        // for tests; otherwise the seed picks one so each launch can be a
        // different body without breaking determinism.
        let personaLabel: String = {
            if let persona, personaLabels.contains(persona) { return persona }
            // Roughly one launch in three, blend two presets into a genuinely
            // new body the curated catalog never named — averaged biases, an
            // honest hybrid label — so every login can meet someone new.
            if rng.int(1...100) <= 35 {
                let a = personaLabels[rng.int(0..<personaLabels.count)]
                var b = personaLabels[rng.int(0..<personaLabels.count)]
                var attempts = 0
                while b == a, attempts < 8 {
                    b = personaLabels[rng.int(0..<personaLabels.count)]
                    attempts += 1
                }
                if b != a {
                    let pair = [a, b].sorted()
                    return pair[0] + "×" + pair[1]
                }
            }
            return personaLabels[rng.int(0..<personaLabels.count)]
        }()
        let bias = PersonaBias.forLabel(personaLabel)
        var built: [FakeHealthDay] = []
        built.reserveCapacity(count)
        // Oldest first so today is caused by the month behind it. The public
        // array stays newest-first. No model, no network — a running body.
        var carry = HealthCarry()
        var chronological: [FakeHealthDay] = []
        chronological.reserveCapacity(count)
        for offset in stride(from: count - 1, through: 0, by: -1) {
            let dayStart = calendar.date(byAdding: .day, value: -offset, to: todayStart) ?? todayStart
            let day = makeDay(
                offset: offset,
                dayStart: dayStart,
                calendar: calendar,
                plan: plan,
                bias: bias,
                seed: effectiveSeed,
                carry: carry,
                rng: &rng
            )
            chronological.append(day)
            carry.absorb(day, startingIllness: offset == plan.warmDay)
        }
        built = Array(chronological.reversed())
        // Post-pass: felt-vs-energy calibration. Each day's predicted energy
        // is derived from its trailing nights (suffix), exactly as
        // EnergySchedule does — so the drift `felt - predicted` is the
        // calibration signal: positive means felt better than physics predicts.
        let calibrated = calibrateFeltVsEnergy(days: built, calendar: calendar)
        return FakeHealthPack(days: calibrated, generatedAt: now, seed: effectiveSeed, personaLabel: personaLabel)
    }

    // MARK: - Persona (the body, not the sticker)

    /// Constant offsets a persona applies *after* the month's story is
    /// planned. No extra rng here — short nights, late nights, and the
    /// training week stay seed-shaped so the structural guarantees hold
    /// for every persona. Athlete does not get to erase a planned short
    /// night; stressed does not invent extra sessions.
    fileprivate struct PersonaBias: Sendable {
        var hrv: Int
        var rhr: Int
        var steps: Int
        var calories: Int
        var onsetHourShift: Int
        var extraWake: Bool
        var hydration: Double

        static func forLabel(_ label: String) -> PersonaBias {
            // Blend label ("stressed×nightOwl"): average the two bodies so the
            // hybrid is a real midpoint, never a sticker.
            if label.contains("×") {
                let bases = label.split(separator: "×").map { baseBias(for: String($0)) }
                guard !bases.isEmpty else { return baseBias(for: "balanced") }
                let n = Double(bases.count)
                func avg(_ pick: (PersonaBias) -> Int) -> Int {
                    Int((Double(bases.map(pick).reduce(0, +)) / n).rounded())
                }
                let avgHydration = bases.map(\.hydration).reduce(0, +) / n
                return PersonaBias(
                    hrv: avg(\.hrv),
                    rhr: avg(\.rhr),
                    steps: avg(\.steps),
                    calories: avg(\.calories),
                    onsetHourShift: avg(\.onsetHourShift),
                    extraWake: bases.contains(where: \.extraWake),
                    hydration: avgHydration
                )
            }
            return baseBias(for: label)
        }

        /// The curated catalog. New personas land here; blends compose from these.
        static func baseBias(for label: String) -> PersonaBias {
            switch label {
            case "athlete":
                return PersonaBias(hrv: 10, rhr: -4, steps: 1_800, calories: 80, onsetHourShift: 0, extraWake: false, hydration: 200)
            case "stressed":
                return PersonaBias(hrv: -8, rhr: 5, steps: -400, calories: -20, onsetHourShift: 0, extraWake: true, hydration: -80)
            case "nightOwl":
                return PersonaBias(hrv: 0, rhr: 1, steps: 0, calories: 0, onsetHourShift: 1, extraWake: false, hydration: 0)
            case "lightSleeper":
                return PersonaBias(hrv: -3, rhr: 2, steps: 0, calories: 0, onsetHourShift: 0, extraWake: true, hydration: 0)
            case "highEnergy":
                return PersonaBias(hrv: 4, rhr: -1, steps: 2_200, calories: 90, onsetHourShift: 0, extraWake: false, hydration: 150)
            case "marathoner":
                return PersonaBias(hrv: 12, rhr: -5, steps: 3_200, calories: 140, onsetHourShift: 0, extraWake: false, hydration: 250)
            case "powerlifter":
                return PersonaBias(hrv: 2, rhr: 2, steps: -600, calories: 160, onsetHourShift: 0, extraWake: false, hydration: 300)
            case "newParent":
                return PersonaBias(hrv: -6, rhr: 4, steps: -800, calories: -40, onsetHourShift: 0, extraWake: true, hydration: -120)
            case "shiftWorker":
                return PersonaBias(hrv: -5, rhr: 3, steps: 400, calories: 20, onsetHourShift: 3, extraWake: true, hydration: -40)
            case "weekendWarrior":
                return PersonaBias(hrv: 3, rhr: 0, steps: 1_200, calories: 60, onsetHourShift: 0, extraWake: false, hydration: 100)
            case "earlyBird":
                return PersonaBias(hrv: 2, rhr: -2, steps: 900, calories: 30, onsetHourShift: -2, extraWake: false, hydration: 80)
            case "deskJockey":
                return PersonaBias(hrv: -4, rhr: 3, steps: -2_600, calories: -70, onsetHourShift: 0, extraWake: false, hydration: -60)
            case "yogi":
                return PersonaBias(hrv: 6, rhr: -3, steps: 500, calories: 10, onsetHourShift: 0, extraWake: false, hydration: 120)
            case "insomniac":
                return PersonaBias(hrv: -7, rhr: 5, steps: -300, calories: -10, onsetHourShift: 1, extraWake: true, hydration: -50)
            case "trailRunner":
                return PersonaBias(hrv: 8, rhr: -4, steps: 2_600, calories: 120, onsetHourShift: 0, extraWake: false, hydration: 200)
            case "socialite":
                return PersonaBias(hrv: -2, rhr: 2, steps: 700, calories: 40, onsetHourShift: 1, extraWake: false, hydration: -100)
            case "recovering":
                return PersonaBias(hrv: -3, rhr: 1, steps: -1_500, calories: -30, onsetHourShift: 0, extraWake: true, hydration: 50)
            default:
                return PersonaBias(hrv: 0, rhr: 0, steps: 0, calories: 0, onsetHourShift: 0, extraWake: false, hydration: 0)
            }
        }
    }

    // MARK: - Shape of the month

    /// Which days are rough, which evenings have something in them, and where
    /// the training week starts.
    ///
    /// This exists because the shape used to be hardcoded to the offset —
    /// `offset == 3 || offset == 10` was always the short nights, `offset % 7`
    /// was always the training week. The seed only ever jittered values *inside*
    /// a fixed story, so every run told the same month twice removed: same bad
    /// Tuesday, same rest day, same debt arc. Someone testing for an afternoon
    /// stops reading it and starts recognising it.
    ///
    /// The guarantees the tests depend on are structural here, not probabilistic
    /// — picked by shuffling a candidate list and taking a fixed count, rather
    /// than rolling per day and hoping. A per-day roll would satisfy
    /// `testStreamHasShortNightsAndWorkouts` on almost every seed and fail on a
    /// few, and since the app now re-seeds per session, "almost every" is a bug
    /// that ships and never reproduces.
    /// `fileprivate`, not internal: it takes the file-private `SplitMix64` in
    /// its initializer, and Swift requires a declaration be no more visible
    /// than the types in its signature. Internal here fails only when the
    /// module interface is emitted, which is why it built locally in every
    /// balance and gate check and died in CI.
    fileprivate struct DayPlan {
        /// Never includes 0: today has to stay citable (`> 5h`, deep and REM
        /// both non-zero) for the pack to be worth anything on first launch.
        var shortNights: Set<Int> = []
        var lateNights: Set<Int> = []
        /// Offset into the 7-day training rotation, so the week does not always
        /// begin on the same day of the pack.
        var trainingPhase: Int = 0
        /// One historical day (never today) runs warm so ARIA's risk path has
        /// a temperature story without making first-launch "today" a fever.
        var warmDay: Int = 2

        fileprivate init(count: Int, rng: inout SplitMix64) {
            var candidates = Array(1..<max(2, count))
            // Fisher-Yates with the same rng, so the pick stays seed-determined.
            if candidates.count > 1 {
                for i in stride(from: candidates.count - 1, to: 0, by: -1) {
                    let j = rng.int(0...i)
                    candidates.swapAt(i, j)
                }
            }
            let shortCount = min(candidates.count, 3 + rng.int(0...2))
            shortNights = Set(candidates.prefix(shortCount))

            let remaining = candidates.dropFirst(shortCount)
            let lateCount = min(remaining.count, 2 + rng.int(0...2))
            lateNights = Set(remaining.prefix(lateCount))

            trainingPhase = rng.int(0...6)
            let leftover = Array(remaining.dropFirst(lateCount))
            warmDay = leftover.first ?? candidates.last ?? 2
        }
    }

    // MARK: - Day synthesis

    private static func makeDay(
        offset: Int,
        dayStart: Date,
        calendar: Calendar,
        plan: DayPlan,
        bias: PersonaBias,
        seed: Int,
        carry: HealthCarry,
        rng: inout SplitMix64
    ) -> FakeHealthDay {
        let weekday = calendar.component(.weekday, from: dayStart)   // 1 = Sunday
        let isWeekend = weekday == 1 || weekday == 7
        let planned = session(offset: offset, phase: plan.trainingPhase)
        let workout = adaptSession(planned, carry: carry, offset: offset)

        // The evening that precedes this day's night. Generated first, because
        // everything below reads from it.
        let social = socialEvent(
            offset: offset,
            dayStart: dayStart,
            calendar: calendar,
            isWeekend: isWeekend,
            plannedLate: plan.lateNights.contains(offset),
            rng: &rng
        )

        let shortNight = plan.shortNights.contains(offset)
        let lateNight = plan.lateNights.contains(offset) || (social?.ranLate ?? false)
        let hardSessionYesterday = workout?.intensity == "high"

        var asleepMinutes: Int
        if shortNight {
            asleepMinutes = 5 * 60 + rng.int(20...50)
        } else if lateNight {
            asleepMinutes = 6 * 60 + rng.int(10...35)
        } else {
            asleepMinutes = 7 * 60 + rng.int(5...50)
        }
        // Drinks fragment sleep more reliably than they shorten it, but a big
        // night does both.
        if let social, social.drinks >= 3 {
            asleepMinutes -= rng.int(15...40)
        }
        // Today must stay citable no matter what the evening did.
        if offset == 0 { asleepMinutes = max(asleepMinutes, 5 * 60 + 25) }
        // Rebound: two short nights buy a longer one, unless this night was planned short.
        if offset != 0, !shortNight, carry.consecutiveShort >= 2 {
            asleepMinutes += 25 + min(20, carry.sleepDebtMinutes / 12)
        }
        if offset != 0, carry.illnessDaysLeft > 0 {
            asleepMinutes += 18
        }
        asleepMinutes = max(4 * 60 + 40, min(9 * 60 + 10, asleepMinutes))

        var onsetHour = 23
        var onsetMinute = rng.int(0...40)
        if lateNight {
            onsetHour = 0
            onsetMinute = rng.int(10...35)
        } else if shortNight {
            onsetHour = 0
            onsetMinute = rng.int(5...25)
        } else if isWeekend {
            onsetMinute = rng.int(20...55)
        }
        // Night-owl later clock — never used to *invent* a short night.
        if bias.onsetHourShift != 0, !shortNight, !lateNight {
            onsetHour = (onsetHour + bias.onsetHourShift) % 24
        }

        let onsetDay = (onsetHour >= 18)
            ? (calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart)
            : dayStart
        var onsetParts = calendar.dateComponents([.year, .month, .day], from: onsetDay)
        onsetParts.hour = onsetHour
        onsetParts.minute = onsetMinute
        let onset = calendar.date(from: onsetParts) ?? dayStart.addingTimeInterval(-8 * 3600)

        let isFragmented = offset > 0 && !shortNight && rng.int(1...100) <= 14
        let fragmentedExtraWake = isFragmented ? rng.int(20...42) : 0
        var nightSegmentsList = nightSegments(
            onset: onset,
            asleepMinutes: asleepMinutes,
            extraWake: bias.extraWake,
            fragmentedExtraWake: fragmentedExtraWake,
            rng: &rng
        )
        // Watch-off-wrist inflation: extra awake that is not real fragmentation.
        // Modeled as 8% of nights getting 15–32 min of spurious awake appended.
        let watchOffInflatedMinutes: Int = {
            guard offset > 0, rng.int(1...100) <= 8, !isFragmented else { return 0 }
            return rng.int(15...32)
        }()
        if watchOffInflatedMinutes > 0, let last = nightSegmentsList.last {
            // Append a trailing watch-off awake segment (watch removed before true wake).
            let extra = SleepStageSegment(start: last.end, end: last.end.addingTimeInterval(Double(watchOffInflatedMinutes) * 60), stage: .awake)
            nightSegmentsList.append(extra)
        }
        let night = SleepNight(segments: nightSegmentsList)
        let sleepScore = scoreNight(night)

        var hrv = 52 + rng.int(-6...8) + bias.hrv
        var rhr = 58 + rng.int(-4...5) + bias.rhr
        // Pull toward the running week so a bad stretch is a trend, not noise.
        hrv = (hrv + carry.hrvEMA) / 2
        if shortNight || hardSessionYesterday {
            hrv -= rng.int(8...14)
            rhr += rng.int(3...7)
        }
        if carry.sleepDebtMinutes > 70 {
            hrv -= min(10, carry.sleepDebtMinutes / 18)
            rhr += min(4, carry.sleepDebtMinutes / 40)
        }
        if carry.illnessDaysLeft > 0, offset != 0 {
            hrv -= 6
            rhr += 3
        }
        if carry.acuteLoad > 150 {
            hrv -= 3
        }
        // Alcohol is the clearest single-night signal in real HRV data, so it is
        // the clearest thing for ARIA to have an opinion about here.
        if let social {
            hrv -= social.drinks * rng.int(2...4)
            rhr += social.drinks >= 2 ? rng.int(2...5) : 0
            if social.ranLate { rhr += rng.int(1...3) }
        }
        hrv = min(95, max(28, hrv))
        rhr = min(78, max(48, rhr))

        var steps = 7_400 + rng.int(-1_800...2_600) + bias.steps
        var calories = 380 + rng.int(-80...140) + bias.calories
        if let workout {
            steps += workout.type == .cardio || workout.type == .hiit ? 2_400 : 900
            calories += workout.durationMinutes * 6
        }
        if isWeekend { steps += rng.int(-1_500...900) }
        if social?.kind == .travelDay { steps += rng.int(1_200...3_400) }
        if offset == 0 {
            // "Today so far" — not a finished day.
            steps = min(steps, 8_600)
        }

        var hydration = Double(1_180 + rng.int(0...900)) + bias.hydration
        if let social, social.drinks >= 2 { hydration -= Double(rng.int(80...260)) }

        let markers = dayMarkers(
            offset: offset,
            dayStart: dayStart,
            calendar: calendar,
            isWeekend: isWeekend,
            workout: workout,
            social: social,
            rng: &rng
        )

        let (felt, baseStory) = feltAndStory(
            offset: offset,
            shortNight: shortNight,
            lateNight: lateNight,
            social: social,
            workout: workout,
            hrv: hrv,
            sleepScore: sleepScore
        )
        let storyLine = causalStory(baseStory, carry: carry, hrv: hrv, offset: offset)

        // Tenths of a degree via int so SplitMix64 stays the only rng.
        let bodyTemp: Double
        if offset == 0 {
            // Today stays citable. The fever arc lives on earlier days.
            bodyTemp = 97.7 + Double(rng.int(0...8)) / 10
        } else if offset == plan.warmDay {
            bodyTemp = 100.4 + Double(rng.int(0...4)) / 10
        } else if carry.illnessDaysLeft > 0 {
            bodyTemp = 99.1 + Double(rng.int(0...6)) / 10
        } else {
            bodyTemp = 97.7 + Double(rng.int(0...8)) / 10
        }

        // Daytime nap — 12% of non-today days, 20–50 min in the 12–16 window.
        // Never on a fragmented night (too much chaos for one day) and never
        // today (today is still being written).
        let nap: SleepNight? = {
            guard offset > 0, !isFragmented, rng.int(1...100) <= 12 else { return nil }
            let napStartHour = rng.int(12...15)
            let napStartMinute = rng.int(0...40)
            guard let napStart = calendar.date(bySettingHour: napStartHour, minute: napStartMinute, second: 0, of: dayStart) else { return nil }
            let napMinutes = rng.int(20...50)
            let napSegments = napSegments(start: napStart, minutes: napMinutes, rng: &rng)
            return SleepNight(segments: napSegments)
        }()

        let feltAnchor = feltEnergyAnchor(for: felt)
        // predictedEnergyAtWake is filled in a post-pass after the pack is built,
        // when trailing nights are available to estimate phase.

        return FakeHealthDay(
            dayStart: dayStart,
            isoDate: isoDate(dayStart, calendar: calendar),
            night: night,
            sleepScore: sleepScore,
            hrvMs: hrv,
            restingHR: rhr,
            steps: max(2_000, steps),
            activeCalories: max(120, calories),
            hydrationMl: max(600, hydration),
            workout: workout,
            markers: markers,
            social: social.map { [$0] } ?? [],
            felt: felt,
            storyLine: storyLine,
            cycle: FakeCycleOverlay.facts(offsetFromToday: offset, seed: seed),
            bodyTemperatureF: bodyTemp,
            nap: nap,
            isFragmented: isFragmented,
            watchOffInflatedMinutes: watchOffInflatedMinutes,
            predictedEnergyAtWake: nil,
            feltEnergyAnchor: feltAnchor
        )
    }


    /// Running body. Updated oldest → newest. Deterministic. No cloud.
    fileprivate struct HealthCarry {
        var sleepDebtMinutes: Int = 0
        var consecutiveShort: Int = 0
        var illnessDaysLeft: Int = 0
        var hrvEMA: Int = 54
        var acuteLoad: Int = 0

        mutating func absorb(_ day: FakeHealthDay, startingIllness: Bool) {
            let slept = day.night.totalMinutes
            let gap = max(0, (7 * 60 + 20) - Int(slept))
            sleepDebtMinutes = min(240, (sleepDebtMinutes * 2 / 3) + gap / 2)
            if Int(slept) < 6 * 60 {
                consecutiveShort += 1
            } else {
                consecutiveShort = 0
            }
            if startingIllness {
                illnessDaysLeft = 2
            } else if illnessDaysLeft > 0 {
                illnessDaysLeft -= 1
            }
            let load: Int
            switch day.workout?.intensity {
            case "high": load = 42
            case "moderate": load = 24
            case "low": load = 10
            default: load = 0
            }
            acuteLoad = min(220, acuteLoad * 3 / 4 + load)
            hrvEMA = (hrvEMA * 3 + day.hrvMs) / 4
        }
    }

    /// High strain or stacked debt changes the session. Strength type is kept
    /// so the month still has a liftable story; intensity is what yields.
    private static func adaptSession(
        _ workout: FakeHealthWorkout?,
        carry: HealthCarry,
        offset: Int
    ) -> FakeHealthWorkout? {
        guard offset != 0, let workout else { return workout }
        if carry.illnessDaysLeft > 0 {
            return FakeHealthWorkout(
                name: "Easy walk",
                type: .mobility,
                durationMinutes: 22,
                intensity: "low",
                volume: 0
            )
        }
        if carry.sleepDebtMinutes > 120, workout.intensity == "high" {
            return FakeHealthWorkout(
                name: "Deload \(workout.name)",
                type: workout.type,
                durationMinutes: max(30, workout.durationMinutes - 18),
                intensity: "low",
                volume: workout.volume / 2
            )
        }
        if carry.acuteLoad > 150, workout.type == .cardio {
            return FakeHealthWorkout(
                name: "Recovery spin",
                type: .cardio,
                durationMinutes: 28,
                intensity: "low",
                volume: 0
            )
        }
        return workout
    }

    private static func causalStory(_ base: String, carry: HealthCarry, hrv: Int, offset: Int) -> String {
        if offset == 0 { return base }
        if carry.illnessDaysLeft > 0 {
            return base + " Temperature is still up from the warm stretch, so the session yielded."
        }
        let under = carry.hrvEMA - hrv
        if carry.consecutiveShort >= 2 {
            return base + " That is night \(carry.consecutiveShort) short — HRV is following the debt, not the calendar."
        }
        if carry.sleepDebtMinutes > 90, under >= 4 {
            return base + " HRV is \(under) ms under the running week."
        }
        if carry.acuteLoad > 150 {
            return base + " Load from the last few sessions is still on the body."
        }
        return base
    }

    /// A sentence a companion could say. Derived from the day's own facts so
    /// it can never contradict the numbers ARIA is about to cite.
    private static func feltAndStory(
        offset: Int,
        shortNight: Bool,
        lateNight: Bool,
        social: FakeSocialEvent?,
        workout: FakeHealthWorkout?,
        hrv: Int,
        sleepScore: Int
    ) -> (String, String) {
        if let social {
            if social.drinks >= 3 || social.ranLate {
                return ("spent", "\(social.title) ran late — the night after is still paying for it.")
            }
            return ("social", "\(social.title) sat on the evening, and the night followed that shape.")
        }
        if shortNight {
            return ("thin", "Sleep came up short, so the morning feels heavier than the calendar.")
        }
        if lateNight {
            return ("groggy", "Bedtime drifted, which is why the morning feels a half-step behind.")
        }
        if let workout, workout.intensity == "high" {
            return ("sore", "\(workout.name) was a real session — the body is still absorbing it.")
        }
        if sleepScore >= 85 && hrv >= 55 {
            return ("rebuilt", "Quiet night, actual rebuild. This is the version of you that can train.")
        }
        if offset == 0 {
            return ("steady", "Today is still being written — sleep is in, the rest is in motion.")
        }
        return ("steady", "An ordinary day — useful, not dramatic.")
    }

    // MARK: - Evenings

    private static func socialEvent(
        offset: Int,
        dayStart: Date,
        calendar: Calendar,
        isWeekend: Bool,
        plannedLate: Bool,
        rng: inout SplitMix64
    ) -> FakeSocialEvent? {
        // Today's evening has not happened yet.
        guard offset > 0 else { return nil }
        let odds = plannedLate ? 100 : (isWeekend ? 55 : 18)
        guard rng.int(1...100) <= odds else { return nil }

        let kind: FakeSocialEvent.Kind = {
            if isWeekend {
                return [.dinnerOut, .drinks, .party, .dateNight, .familyTime][rng.int(0...4)]
            }
            return [.dinnerOut, .workEvent, .familyTime, .drinks, .travelDay][rng.int(0...4)]
        }()

        let title: String
        let drinks: Int
        switch kind {
        case .dinnerOut:  title = "Dinner out";        drinks = rng.int(0...2)
        case .drinks:     title = "Drinks with mates"; drinks = rng.int(2...5)
        case .party:      title = "Birthday party";    drinks = rng.int(2...6)
        case .dateNight:  title = "Date night";        drinks = rng.int(0...3)
        case .familyTime: title = "Family dinner";     drinks = rng.int(0...1)
        case .workEvent:  title = "Work dinner";       drinks = rng.int(0...3)
        case .travelDay:  title = "Travel day";        drinks = 0
        }

        let startHour = kind == .travelDay ? rng.int(6...10) : rng.int(18...21)
        let eveningDay = calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        var parts = calendar.dateComponents([.year, .month, .day], from: eveningDay)
        parts.hour = startHour
        parts.minute = rng.int(0...50)
        let start = calendar.date(from: parts) ?? dayStart

        let minutes = kind == .travelDay ? rng.int(180...520) : rng.int(70...260)
        let ranLate = plannedLate
            || (kind != .travelDay && startHour + (minutes / 60) >= 24)
            || drinks >= 4

        return FakeSocialEvent(
            kind: kind,
            title: title,
            start: start,
            minutes: minutes,
            drinks: drinks,
            ranLate: ranLate
        )
    }

    // MARK: - Places

    /// Synthetic anchor. Not a real address, and deliberately not derived from
    /// anything on the device — the pack must never look like it learned where
    /// someone actually lives.
    private static let anchorLatitude = 37.7840
    private static let anchorLongitude = -122.4070

    private static func jitter(_ base: Double, rng: inout SplitMix64) -> Double {
        base + Double(rng.int(-260...260)) / 10_000.0
    }

    private static func dayMarkers(
        offset: Int,
        dayStart: Date,
        calendar: Calendar,
        isWeekend: Bool,
        workout: FakeHealthWorkout?,
        social: FakeSocialEvent?,
        rng: inout SplitMix64
    ) -> [FakeLifestyleMarker] {
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? dayStart
        }
        func marker(_ kind: FakeLifestyleMarker.Kind, _ name: String, _ start: Date, _ minutes: Int) -> FakeLifestyleMarker {
            FakeLifestyleMarker(
                kind: kind,
                name: name,
                arrival: start,
                minutes: minutes,
                latitude: jitter(anchorLatitude, rng: &rng),
                longitude: jitter(anchorLongitude, rng: &rng)
            )
        }

        var out: [FakeLifestyleMarker] = [marker(.home, "Home", at(6, rng.int(10...50)), rng.int(60...150))]

        if !isWeekend, social?.kind != .travelDay {
            out.append(marker(.work, "Office", at(9, rng.int(0...40)), rng.int(300...520)))
            if rng.int(1...100) <= 45 {
                out.append(marker(.cafe, ["Blue Bottle", "Corner Coffee", "Sightglass"][rng.int(0...2)], at(8, rng.int(0...45)), rng.int(10...35)))
            }
        } else if social?.kind == .travelDay {
            out.append(marker(.travel, "Airport", at(rng.int(7...11)), rng.int(90...240)))
        } else {
            if rng.int(1...100) <= 55 {
                out.append(marker(.park, ["Riverside Park", "The Common", "Hill Trail"][rng.int(0...2)], at(rng.int(9...12)), rng.int(40...110)))
            }
            if rng.int(1...100) <= 40 {
                out.append(marker(.market, "Farmers Market", at(rng.int(10...13)), rng.int(25...70)))
            }
        }

        if workout != nil {
            out.append(marker(.gym, "Iron Works Gym", at(rng.int(17...19)), rng.int(45...80)))
        }

        if let social {
            let kind: FakeLifestyleMarker.Kind
            let name: String
            switch social.kind {
            case .drinks, .party:            kind = .bar;        name = ["The Alibi", "Third Rail", "Lucky's"][rng.int(0...2)]
            case .dinnerOut, .dateNight:     kind = .restaurant; name = ["Osteria", "Nopalito", "Kin Khao"][rng.int(0...2)]
            case .workEvent:                 kind = .restaurant; name = "Company dinner"
            case .familyTime:                kind = .home;       name = "Family's place"
            case .travelDay:                 kind = .travel;     name = "In transit"
            }
            out.append(marker(kind, name, social.start, social.minutes))
        }

        return out.sorted { $0.arrival < $1.arrival }
    }

    private static func session(offset: Int, phase: Int) -> FakeHealthWorkout? {
        // Mon / Wed / Fri strength, Saturday conditioning, Sunday mobility.
        // `offset` 0 is today; the week is a stable 7-day rotation so tests do
        // not depend on "what day is it", and `phase` shifts where that rotation
        // begins so the same pack index is not always the same session.
        //
        // Today (offset 0) stays open regardless of phase: ARIA writes that
        // session from this pack's own sleep and HRV.
        if offset == 0 { return nil }
        switch (offset + phase) % 7 {
        case 0:
            return nil
        case 2:
            return FakeHealthWorkout(
                name: "Lower Body Strength",
                type: .strength,
                durationMinutes: 62,
                intensity: "high",
                volume: 22_400
            )
        case 4:
            return FakeHealthWorkout(
                name: "Push / Pull",
                type: .strength,
                durationMinutes: 50,
                intensity: "moderate",
                volume: 16_800
            )
        case 5:
            return FakeHealthWorkout(
                name: "Zone 2 + strides",
                type: .cardio,
                durationMinutes: 40,
                intensity: "moderate",
                volume: 0
            )
        case 6:
            return offset % 14 == 6 ? FakeHealthWorkout(
                name: "Mobility & Recovery",
                type: .mobility,
                durationMinutes: 25,
                intensity: "low",
                volume: 0
            ) : nil
        default:
            return nil
        }
    }

    private static func nightSegments(
        onset: Date,
        asleepMinutes: Int,
        extraWake: Bool = false,
        fragmentedExtraWake: Int = 0,
        rng: inout SplitMix64
    ) -> [SleepStageSegment] {
        var cursor = onset
        var remaining = Double(asleepMinutes)
        var segments: [SleepStageSegment] = []
        var cycle = 0
        var didFragment = false
        while remaining > 12 {
            let core = min(remaining, Double(rng.int(38...52)))
            segments.append(segment(&cursor, minutes: core, .core))
            remaining -= core
            guard remaining > 8 else { break }

            let deep = min(remaining, Double(rng.int(14...24)))
            segments.append(segment(&cursor, minutes: deep, .deep))
            remaining -= deep
            guard remaining > 8 else { break }

            let rem = min(remaining, Double(rng.int(12...22)))
            segments.append(segment(&cursor, minutes: rem, .rem))
            remaining -= rem

            // Fragmentation: one long mid-night wake (22–42 min) inserted once,
            // after at least one full cycle, to create two distinct sleep bouts.
            if !didFragment, fragmentedExtraWake > 0, cycle >= 1, remaining > Double(fragmentedExtraWake) + 10 {
                segments.append(segment(&cursor, minutes: Double(fragmentedExtraWake), .awake))
                didFragment = true
                // Don't also insert the usual micro-wake in the same cycle.
            } else if (cycle % 2 == 1 || extraWake), remaining > 20 {
                let wake = Double(rng.int(4...8))
                segments.append(segment(&cursor, minutes: wake, .awake))
            }
            cycle += 1
            if cycle > 8 { break }
        }
        if remaining > 4 {
            segments.append(segment(&cursor, minutes: remaining, .core))
        }
        return segments
    }

    private static func napSegments(
        start: Date,
        minutes: Int,
        rng: inout SplitMix64
    ) -> [SleepStageSegment] {
        var cursor = start
        var remaining = Double(minutes)
        var segs: [SleepStageSegment] = []
        // Naps are core-heavy, little deep, rare REM — distinct from nights.
        if remaining > 8 {
            let core = min(remaining, Double(rng.int(12...22)))
            segs.append(segment(&cursor, minutes: core, .core))
            remaining -= core
        }
        if remaining > 8 {
            let awake = Double(rng.int(1...3))
            segs.append(segment(&cursor, minutes: awake, .awake))
            remaining -= awake
        }
        if remaining > 10, rng.int(1...100) <= 35 {
            let deep = min(remaining, Double(rng.int(6...14)))
            segs.append(segment(&cursor, minutes: deep, .deep))
            remaining -= deep
        }
        if remaining > 4 {
            segs.append(segment(&cursor, minutes: remaining, .core))
        }
        return segs
    }

    private static func segment(
        _ cursor: inout Date,
        minutes: Double,
        _ stage: SleepStage
    ) -> SleepStageSegment {
        let start = cursor
        let end = start.addingTimeInterval(minutes * 60)
        cursor = end
        return SleepStageSegment(start: start, end: end, stage: stage)
    }

    private static func scoreNight(_ night: SleepNight) -> Int {
        let hours = night.totalMinutes / 60
        let duration = min(100, (hours / 8) * 100)
        let deep = min(100, (night.deepMinutes / 90) * 100)
        let rem = min(100, (night.remMinutes / 90) * 100)
        let awakePenalty = min(20, night.awakeMinutes * 0.4)
        return min(100, max(40, Int(((duration * 0.45) + (deep * 0.3) + (rem * 0.25) - awakePenalty).rounded())))
    }

    /// Maps felt string to a numeric energy anchor for calibration.
    static func feltEnergyAnchor(for felt: String) -> Double {
        switch felt {
        case "rebuilt": return 0.78
        case "steady": return 0.52
        case "sore": return 0.48
        case "social": return 0.46
        case "groggy": return 0.38
        case "thin": return 0.34
        case "spent": return 0.28
        default: return 0.52
        }
    }

    /// Post-pass: computes predicted energy at wake for each day from its
    /// trailing nights, mirroring EnergySchedule/CircadianRhythm. Needs at
    /// least 5 nights to place a phase, exactly like the real schedule.
    static func calibrateFeltVsEnergy(days: [FakeHealthDay], calendar: Calendar) -> [FakeHealthDay] {
        // Nights oldest-first for the engine (suffix window).
        let nightsOrdered = days.reversed().map { $0.night }
        var result = days
        for idx in days.indices {
            // idx 0 = today (newest)
            // Trailing nights *before* this day's night — what was known at wake.
            // For today, that's days[1...]; for day 5, days[6...].
            let trailingCount = days.count - idx - 1
            guard trailingCount >= 5 else { continue }
            let trailing = Array(nightsOrdered.prefix(trailingCount).suffix(14))
            // Need enough nights with valid onset/wake.
            let valid = trailing.filter { $0.start != nil && $0.end != nil }
            guard valid.count >= 5 else { continue }
            let circNights = valid.map { n -> CircadianRhythm.Night in
                CircadianRhythm.Night(onset: n.start!, wake: n.end!, asleepHours: n.totalMinutes / 60)
            }
            guard let phase = CircadianRhythm.phase(from: circNights, calendar: calendar) else { continue }
            guard let wake = days[idx].night.end else { continue }
            let wakeHour = CircadianRhythm.hourOfDay(wake, calendar: calendar)
            // Use trailing debt/need for the energy at this wake.
            let need = CircadianRhythm.sleepNeedHours(from: circNights)
            let debt = CircadianRhythm.sleepDebtHours(nights: circNights, need: need)
            let hoursAwake = CircadianRhythm.hoursAwake(atHour: wakeHour, phase: phase)
            let predicted = CircadianRhythm.energy(atHour: wakeHour, phase: phase, hoursAwake: hoursAwake, sleepDebtHours: debt, sleepNeedHours: need)
            result[idx].predictedEnergyAtWake = predicted
        }
        return result
    }

    /// Drift for validation: felt anchor minus predicted. Positive = felt
    /// better than physics predicts (e.g. good placebo), negative = felt
    /// worse (fragmentation, alcohol, stress not in the physics).
    public static func drift(_ day: FakeHealthDay) -> Double? {
        guard let pred = day.predictedEnergyAtWake else { return nil }
        return day.feltEnergyAnchor - pred
    }

    /// Aggregate calibration summary for the whole pack — mean absolute drift
    /// and count of days where felt strongly diverges (>0.22) from predicted.
    public static func calibrationSummary(for pack: FakeHealthPack) -> (meanAbsDrift: Double, divergentDays: Int, total: Int) {
        let drifts = pack.days.compactMap { drift($0).map { abs($0) } }
        guard !drifts.isEmpty else { return (0, 0, 0) }
        let mean = drifts.reduce(0, +) / Double(drifts.count)
        let divergent = pack.days.filter { day in
            guard let d = drift(day) else { return false }
            return abs(d) > 0.22
        }.count
        return (mean, divergent, drifts.count)
    }

    private static func isoDate(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dayKeyCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: - SplitMix64

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound) + 1
        return range.lowerBound + Int(next() % span)
    }

    mutating func int(_ range: Range<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound)
        guard span > 0 else { return range.lowerBound }
        return range.lowerBound + Int(next() % span)
    }
}

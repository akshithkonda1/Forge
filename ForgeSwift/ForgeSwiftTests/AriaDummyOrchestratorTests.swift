import XCTest
@testable import ForgeSwift
import ForgeCore

// Dummy orchestra only — compiled out with it (FORGE_DUMMY_ORCHESTRA).
#if FORGE_DUMMY_ORCHESTRA

/// Locks the dummy orchestra as a local fill-in for the unfinished backend:
/// multi-causal turns, transcript follow-ups, Forge-local events, refer-out,
/// and no off-device LLM.
@MainActor
final class AriaDummyOrchestratorTests: XCTestCase {

    func testReplayProbeMatchesFirstSpeak() async {
        AriaReplyVariety.reset()
        defer { AriaReplyVariety.reset() }
        let store = makeStore()
        store.health.dailyMetrics.hrv = 58
        store.health.dailyMetrics.totalSleep = 420
        store.health.readiness.overall = 72
        let prompt = "How did I sleep last night?"
        _ = AriaReplyVariety.beginTurn(prompt: prompt)
        let first = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .sleep,
            agents: ["sleep"],
            replay: true
        )
        let replay = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .sleep,
            agents: ["sleep"],
            replay: true
        )
        XCTAssertTrue(
            PromptGuard.passes(
                firstRecommendation: first.recommendation,
                secondRecommendation: replay.recommendation,
                firstResponseType: first.responseType,
                secondResponseType: replay.responseType,
                firstConfidence: first.confidence,
                secondConfidence: replay.confidence
            ),
            "first=\(first.message)\nreplay=\(replay.message)"
        )
        XCTAssertFalse(first.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testRepeatPromptStillProbesConsistently() async {
        AriaReplyVariety.reset()
        defer { AriaReplyVariety.reset() }
        let store = makeStore()
        store.health.dailyMetrics.hrv = 58
        store.health.dailyMetrics.totalSleep = 420
        let prompt = "What should I train today?"
        _ = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        _ = AriaReplyVariety.beginTurn(prompt: prompt)
        let first = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .workout,
            agents: ["workout"],
            replay: true
        )
        let replay = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .workout,
            agents: ["workout"],
            replay: true
        )
        XCTAssertTrue(
            PromptGuard.passes(
                firstRecommendation: first.recommendation,
                secondRecommendation: replay.recommendation,
                firstResponseType: first.responseType,
                secondResponseType: replay.responseType,
                firstConfidence: first.confidence,
                secondConfidence: replay.confidence
            ),
            "first=\(first.message)\nreplay=\(replay.message)"
        )
    }

    func testStaysLocalFillIn() {
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
        XCTAssertFalse(AriaDummyOrchestrator.writesCalendarEvents)
        XCTAssertFalse(AriaDummyTurn.usesOffDeviceLLM)
        XCTAssertFalse(AriaDummyTurn.writesCalendarEvents)
    }

    func testSwarmReadsWearablesWithoutAModel() async throws {
        let ledgerKey = AriaKnowledgeLedgerStore.defaultsKey
        let previousLedger = UserDefaults.standard.data(forKey: ledgerKey)
        defer {
            if let previousLedger {
                UserDefaults.standard.set(previousLedger, forKey: ledgerKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ledgerKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: ledgerKey)

        let store = makeStore()
        store.health.dailyMetrics.hrv = 42
        store.health.dailyMetrics.totalSleep = 300
        store.health.dailyMetrics.steps = 8000
        store.health.metricSources = ["whoop", "apple-health", "oura"]

        let reply = await AriaDummyOrchestrator.reply(
            text: "What should I train today?",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let picture = try XCTUnwrap(AriaDummyOrchestrator.lastSwarmPicture)
        XCTAssertEqual(picture.name, "swarm")
        XCTAssertEqual(picture.slotName, "Grok")
        XCTAssertTrue(picture.agentic)
        XCTAssertEqual(picture.stages, ["read", "evaluate", "write"])
        let present = Set(picture.sources.filter(\.present).map(\.id))
        XCTAssertTrue(present.contains("whoop"))
        XCTAssertTrue(present.contains("oura"))
        XCTAssertTrue(present.contains("apple-watch"))
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
        XCTAssertTrue(reply.confidenceReason?.contains("swarm") == true, reply.confidenceReason ?? "")
        XCTAssertTrue(reply.confidenceReason?.contains("live-stream") == true, reply.confidenceReason ?? "")
        XCTAssertFalse(reply.message.contains("HRV"))
        XCTAssertEqual(
            AriaKnowledgeLedgerStore.load().latestSummary(kind: "swarm_picture"),
            picture.headline
        )
    }

    func testLiveGroundingStreamFeedsDummyWithoutInventingSleep() async throws {
        AriaLiveGroundingHub.shared.resetForTests()
        defer { AriaLiveGroundingHub.shared.resetForTests() }

        let store = makeStore()
        store.health.dailyMetrics.totalSleep = 0
        store.health.dailyMetrics.hrv = 0
        store.health.sleepData = []
        store.health.readiness.overall = 0
        store.health.usingTestReadyHealthPack = false
        store.health.healthKitLive = false

        // Empty board — stream should mark empty, Dummy must not invent last-night hours.
        AriaLiveGroundingHub.shared.publish(from: store, force: true)
        let emptyReply = await AriaDummyOrchestrator.reply(
            text: "How did I sleep?",
            store: store,
            agent: .sleep,
            agents: ["sleep"]
        )
        let emptySnap = try XCTUnwrap(AriaDummyOrchestrator.lastGroundingSnapshot)
        XCTAssertEqual(emptySnap.source, .empty)
        XCTAssertNil(emptySnap.sleepHours)
        XCTAssertTrue(emptyReply.confidenceReason?.contains("live-stream · empty") == true, emptyReply.confidenceReason ?? "")
        XCTAssertFalse(emptyReply.message.lowercased().contains("rebuild last night"), emptyReply.message)
        XCTAssertFalse(emptyReply.message.lowercased().contains("7.0 hours"), emptyReply.message)

        // Instantaneous stream update with real stored sleep — Dummy must use it.
        store.health.dailyMetrics.totalSleep = 390 // 6.5h
        store.health.dailyMetrics.hrv = 48
        store.health.sleepData = [
            SleepData(
                date: ForgeDates.yyyyMMdd(from: Date()),
                totalHours: 6.5,
                deepMinutes: 70,
                remMinutes: 80,
                lightMinutes: 200,
                awakeMinutes: 20,
                score: 72
            )
        ]
        store.health.readiness.overall = 62
        store.health.healthKitLive = true
        AriaLiveGroundingHub.shared.publish(from: store, force: true)

        var saw: AriaLiveGroundingSnapshot?
        for await snap in AriaLiveGroundingHub.shared.snapshots() {
            saw = snap
            break
        }
        XCTAssertEqual(saw?.sleepHours, 6.5)
        XCTAssertEqual(saw?.source, .healthKit)

        let grounded = await AriaDummyOrchestrator.reply(
            text: "What's on my board?",
            store: store,
            agent: .aria,
            agents: nil
        )
        let snap = try XCTUnwrap(AriaDummyOrchestrator.lastGroundingSnapshot)
        XCTAssertEqual(snap.sleepHours, 6.5)
        XCTAssertEqual(snap.hrvMs, 48)
        XCTAssertEqual(snap.source, .healthKit)
        XCTAssertTrue(grounded.confidenceReason?.contains("live-stream · healthkit") == true, grounded.confidenceReason ?? "")
        XCTAssertTrue(grounded.message.contains("6.5"), grounded.message)
    }

    func testTurnHydratePublishesWithoutInstallingPack() async throws {
        AriaLiveGroundingHub.shared.resetForTests()
        defer { AriaLiveGroundingHub.shared.resetForTests() }

        let store = makeStore()
        store.health.dailyMetrics.totalSleep = 420
        store.health.dailyMetrics.hrv = 55
        store.health.readiness.overall = 74
        store.health.usingTestReadyHealthPack = false
        store.health.healthKitLive = false

        await store.refreshMetricsForAriaTurn(force: true)
        let snap = AriaLiveGroundingHub.shared.latest
        XCTAssertTrue(snap.hasLifeSignal)
        let hours = try XCTUnwrap(snap.sleepHours)
        XCTAssertEqual(hours, 7.0, accuracy: 0.05)
        XCTAssertEqual(snap.hrvMs, 55)
        XCTAssertFalse(store.health.usingTestReadyHealthPack)
        XCTAssertNotNil(store.lastAriaTurnHydrate)
    }

    func testClausesSplitMultiIntentButKeepDecimals() {
        let parts = AriaDummyTurn.clauses(
            in: "I slept badly — what should I train and eat?"
        )
        XCTAssertGreaterThanOrEqual(parts.count, 2)
        XCTAssertTrue(parts.contains { $0.lowercased().contains("slept") })
        XCTAssertTrue(parts.contains { $0.lowercased().contains("train") })
        XCTAssertTrue(parts.contains { $0.lowercased().contains("eat") })
        XCTAssertEqual(
            AriaDummyTurn.clauses(in: "Rest 2.5 minutes then go."),
            ["Rest 2.5 minutes then go."]
        )
        XCTAssertEqual(AriaDummyTurn.clauses(in: ""), [])
    }

    func testFollowUpTable() {
        XCTAssertEqual(AriaDummyTurn.followUp(in: "make it easier"), .easier)
        XCTAssertEqual(AriaDummyTurn.followUp(in: "skip it"), .decline)
        XCTAssertEqual(AriaDummyTurn.followUp(in: "do it"), .accept)
        XCTAssertEqual(AriaDummyTurn.followUp(in: "less legs"), .lessLegs)
        XCTAssertEqual(AriaDummyTurn.followUp(in: "what about sleep"), .askSleep)
        XCTAssertEqual(
            AriaDummyTurn.followUp(in: "I slept badly — what should I train and eat?"),
            .none
        )
    }

    func testReminderIsForgeLocalNotCalendar() {
        let water = AriaDummyTurn.reminder(in: "remind me to drink water")
        XCTAssertEqual(water, .scheduleReminder(kind: .hydration, hour: nil))
        let meal = AriaDummyTurn.reminder(in: "remind me to eat at 1")
        XCTAssertEqual(meal, .scheduleReminder(kind: .meal, hour: 13))
        XCTAssertNil(AriaDummyTurn.reminder(in: "what should I eat"))
    }

    func testInterpretUnionsSleepTrainEat() {
        let signals = AriaIntentInput(
            text: "I slept badly — what should I train and eat?",
            readiness: 48,
            sleepMinutesLastNight: 300,
            consecutiveShortNights: 2,
            rememberedFacts: []
        )
        let turn = AriaDummyTurn.interpret(
            text: "I slept badly — what should I train and eat?",
            agent: .aria,
            agents: [.sleep, .workout, .lifestyle],
            signals: signals,
            sleepWeak: true,
            readinessLow: true
        )
        XCTAssertTrue(turn.domains.contains(.sleep))
        XCTAssertTrue(turn.domains.contains(.training))
        XCTAssertTrue(turn.domains.contains(.nutrition))
        XCTAssertTrue(turn.keepLight)
        XCTAssertEqual(turn.primaryAgent, .workout)
    }

    func testKneeConstrainsPlanInput() {
        let signals = AriaIntentInput(
            text: "knee is angry, skip legs, still train",
            rememberedFacts: ["Injury context: knee"]
        )
        let turn = AriaDummyTurn.interpret(
            text: "knee is angry, skip legs, still train",
            agent: .workout,
            agents: [.workout],
            signals: signals,
            sleepWeak: false,
            readinessLow: false
        )
        XCTAssertTrue(turn.skipLegs)
        XCTAssertTrue(turn.joints.contains("knee"))
        XCTAssertTrue(turn.constrainedPlanInput.lowercased().contains("skip legs"))
    }

    func testReferOutShortCircuitsBeforeTraining() async {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "I have chest pain, what should I train?",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let lower = reply.message.lowercased()
        // Bare chest pain is voice-first triage now: stop, two questions, and
        // the 911 net (ForgeCore AriaSafetyTriage, same copy as the backend).
        XCTAssertTrue(
            lower.contains("chest") || lower.contains("emergency")
                || lower.contains("medical") || lower.contains("call 911")
        )
        XCTAssertNil(reply.richCard)
        XCTAssertTrue(reply.confidenceReason?.contains("referred out") == true)
    }

    func testIdentityStillShortCircuits() async {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "Who are you?",
            store: store,
            agent: .aria
        )
        XCTAssertTrue(reply.message.contains("I'm ARIA"))
    }

    func testMultiIntentReplyMentionsSleepSessionAndFood() async {
        let store = makeStore()
        store.health.sleepData = [
            SleepData(
                date: ForgeDates.yyyyMMdd(from: Date()),
                totalHours: 5.0,
                deepMinutes: 40,
                remMinutes: 50,
                lightMinutes: 180,
                awakeMinutes: 30,
                score: 48
            )
        ]
        store.health.readiness = ReadinessData(
            overall: 46,
            sleepQuality: 42,
            recoveryScore: 44,
            stressLevel: 60,
            energyBank: 40
        )
        let text = "I slept badly — what should I train and eat?"
        let reply = await AriaDummyOrchestrator.reply(
            text: text,
            store: store,
            agent: .workout,
            agents: ["sleep", "workout", "lifestyle"]
        )
        let lower = reply.message.lowercased()
        XCTAssertTrue(
            lower.contains("sleep") || lower.contains("night") || lower.contains("slept"),
            "expected a sleep cause in \(reply.message)"
        )
        // A vague "what should I train" opens the suggestion box instead of
        // guessing a session. Sleep and food still get answered on this turn.
        XCTAssertTrue(
            lower.contains("what part") || lower.contains("target") || lower.contains("where")
                || lower.contains("minute") || lower.contains("session") || store.workout.todayWorkout != nil,
            "expected the body-part box or a session in \(reply.message)"
        )
        XCTAssertTrue(
            lower.contains("eat") || lower.contains("food") || lower.contains("protein"),
            "expected a food beat in \(reply.message)"
        )
        XCTAssertTrue(reply.confidenceReason?.contains("Local fill-in") == true)
    }

    func testKneePlanIsNotHeavyLegs() async throws {
        let store = makeStore()
        store.chat.durableMemoryAnchors = ["Injury context: knee"]
        let reply = await AriaDummyOrchestrator.reply(
            text: "knee is angry, skip legs, still train",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let workout = try XCTUnwrap(store.workout.todayWorkout)
        XCTAssertFalse(
            workout.exercises.contains { AriaDummyTurn.isLegMove($0.name) && workout.exercises.count > 2 },
            "leg-heavy session leaked through: \(workout.exercises.map(\.name))"
        )
        XCTAssertTrue(
            workout.name.lowercased().contains("upper")
                || workout.exercises.contains { !AriaDummyTurn.isLegMove($0.name) }
        )
        XCTAssertTrue(store.chat.durableMemoryAnchors.contains { $0.lowercased().contains("knee") })
        XCTAssertTrue(reply.message.lowercased().contains("leg") || reply.message.lowercased().contains("knee"))
    }

    func testFollowUpEasierMutatesTodayWorkout() async {
        let store = makeStore()
        store.workout.todayWorkout = WorkoutPlan(
            id: "t1",
            name: "Heavy Lower",
            type: .strength,
            duration: 55,
            intensity: .high,
            exercises: [
                Exercise(id: "e1", name: "Back Squat", sets: 4, reps: "5", weight: nil, restSeconds: 120, notes: nil)
            ]
        )
        let reply = await AriaDummyOrchestrator.reply(
            text: "make it easier",
            store: store,
            agent: .aria
        )
        XCTAssertEqual(store.workout.todayWorkout?.intensity, .moderate)
        XCTAssertTrue(reply.message.lowercased().contains("scaled") || reply.message.lowercased().contains("moderate"))
        XCTAssertTrue(AriaDummyOrchestrator.lastAppliedActions.contains(.scaleEasier))
    }

    func testWaterReminderCreatesLocalEventNotCalendar() async {
        let store = makeStore()
        SmartNotificationManager.shared.scheduledReminders.removeAll {
            $0.id.hasPrefix("aria.dummy")
        }
        let reply = await AriaDummyOrchestrator.reply(
            text: "remind me to drink water",
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertTrue(
            SmartNotificationManager.shared.scheduledReminders.contains { $0.id == "aria.dummy.hydration" }
        )
        XCTAssertTrue(
            AriaDummyOrchestrator.lastAppliedActions.contains {
                if case .scheduleReminder(let kind, _) = $0 { return kind == .hydration }
                return false
            }
        )
        XCTAssertTrue(reply.message.lowercased().contains("water") || reply.message.lowercased().contains("nudge"))
        XCTAssertFalse(AriaDummyOrchestrator.writesCalendarEvents)
    }

    func testLogsWaterWithoutOffDeviceLLM() async {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "log that I drank water",
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertTrue(
            AriaDummyOrchestrator.lastAppliedActions.contains {
                if case .logWater(let ml) = $0 { return ml >= 200 }
                return false
            }
        )
        XCTAssertTrue(reply.message.lowercased().contains("water"))
        XCTAssertTrue(store.chat.durableMemoryAnchors.contains { $0.lowercased().contains("water") })
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    func testWritesANoteToTheBoard() async {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "write that down: race on Saturday",
            store: store,
            agent: .aria
        )
        XCTAssertTrue(
            AriaDummyOrchestrator.lastAppliedActions.contains {
                if case .writeNote(let note) = $0 { return note.lowercased().contains("race") }
                return false
            }
        )
        XCTAssertTrue(store.chat.durableMemoryAnchors.contains { $0.lowercased().contains("race") })
        XCTAssertTrue(reply.message.lowercased().contains("race") || reply.message.lowercased().contains("wrote"))
    }

    func testCalisthenicsAskPullsLibraryMoves() async throws {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "give me a calisthenics session",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let workout = try XCTUnwrap(store.workout.todayWorkout)
        XCTAssertTrue(workout.name.localizedCaseInsensitiveContains("calisthenic"))
        XCTAssertFalse(workout.exercises.isEmpty)
        XCTAssertTrue(
            workout.exercises.contains { ExerciseLibrary.match($0.name)?.trainingStyle == .calisthenics }
        )
        XCTAssertTrue(reply.message.lowercased().contains("calisthenic") || reply.message.lowercased().contains("minute"))
    }

    func testRecordsSportAsPartOfTheSession() async throws {
        let store = makeStore()
        store.workout.todayWorkout = WorkoutPlan(
            id: "t1",
            name: "Upper Calisthenics",
            type: .strength,
            duration: 30,
            intensity: .moderate,
            exercises: [
                Exercise(id: "e1", name: "Push-Up", sets: 3, reps: "10", weight: nil, restSeconds: 60, notes: nil)
            ]
        )
        let reply = await AriaDummyOrchestrator.reply(
            text: "I played basketball for 45 minutes",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        XCTAssertTrue(
            AriaDummyOrchestrator.lastAppliedActions.contains {
                if case .recordSport(let name, let minutes, let completed) = $0 {
                    return name == "Basketball" && minutes == 45 && completed
                }
                return false
            }
        )
        XCTAssertTrue(store.workout.todayWorkout?.exercises.contains { $0.name == "Basketball" } == true)
        XCTAssertTrue(store.health.workoutHistory.contains { $0.name == "Basketball" && $0.type == .sportSpecific })
        XCTAssertTrue(reply.message.lowercased().contains("basketball"))
        XCTAssertTrue(reply.message.lowercased().contains("45") || reply.message.lowercased().contains("minute"))
    }

    func testIdentityNamesReadWriteAndSports() async {
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "what can you do",
            store: store,
            agent: .aria
        )
        XCTAssertTrue(reply.message.contains("I'm ARIA"))
        let lower = reply.message.lowercased()
        XCTAssertTrue(lower.contains("read"))
        XCTAssertTrue(lower.contains("write") || lower.contains("board"))
        XCTAssertTrue(lower.contains("calisthenics") || lower.contains("sports"))
        XCTAssertTrue(lower.contains("not a doctor") || lower.contains("not a clinic") || lower.contains("lifestyle coach"))
        XCTAssertTrue(lower.contains("never the titles") || lower.contains("kind"))
    }

    func testCalendarKindsSteerTrainingWithoutLeakingTitles() async throws {
        // Earlier cases in this process persist a weekday pattern. This ask
        // is the no-pattern case: the box opens, then chest still steers
        // around the week.
        let habitsKey = AppStore.trainingHabitsKey
        let habitsPrevious = UserDefaults.standard.data(forKey: habitsKey)
        defer {
            AriaContextStore.shared.applyCalendarIngestTags([])
            if let habitsPrevious {
                UserDefaults.standard.set(habitsPrevious, forKey: habitsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: habitsKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: habitsKey)
        AriaContextStore.shared.applyCalendarIngestTags([
            "calendar:busy:3",
            "calendar:week:busy:9",
            "calendar:evening:busy",
            "calendar:kind:wedding",
            "calendar:kind:game",
            "calendar:kind:travel",
        ])
        let store = makeStore()
        let week = await AriaDummyOrchestrator.reply(
            text: "what's on my calendar",
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        let weekLower = week.message.lowercased()
        XCTAssertTrue(weekLower.contains("wedding"))
        XCTAssertTrue(weekLower.contains("game") || weekLower.contains("trip") || weekLower.contains("flight"))
        XCTAssertTrue(
            weekLower.contains("hero")
                || weekLower.contains("move")
                || weekLower.contains("train around")
                || weekLower.contains("spoken for"),
            "ARIA must think about the week after reading it: \(week.message)"
        )
        XCTAssertFalse(weekLower.contains("jordan"))
        XCTAssertFalse(weekLower.contains("osteria"))
        XCTAssertFalse(AriaDummyOrchestrator.writesCalendarEvents)

        let train = await AriaDummyOrchestrator.reply(
            text: "what should I train today",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        // No learned pattern yet: ARIA asks which body part (the suggestion
        // box) instead of guessing.
        let trainLower = train.message.lowercased()
        XCTAssertTrue(
            trainLower.contains("what part") || trainLower.contains("target") || trainLower.contains("where"),
            "ARIA should ask which body part before planning: \(train.message)"
        )
        XCTAssertNil(store.workout.todayWorkout, "the box asks — it doesn't build yet")

        // Answer the box: chest. The plan must still steer around the calendar.
        let train2 = await AriaDummyOrchestrator.reply(
            text: "chest",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let trainLower2 = train2.message.lowercased()
        XCTAssertTrue(
            trainLower2.contains("wedding")
                || trainLower2.contains("travel")
                || trainLower2.contains("evening")
                || trainLower2.contains("busy"),
            "ARIA must change the session around classified calendar ingest: \(train2.message)"
        )
        XCTAssertFalse(trainLower2.contains("jordan"))
        XCTAssertFalse(AriaDummyOrchestrator.writesCalendarEvents)
        let session = try XCTUnwrap(store.workout.todayWorkout)
        XCTAssertLessThanOrEqual(
            session.duration,
            30,
            "a trip + wedding + evening must shorten the session, not leave a hero block: \(session.duration) min"
        )
        XCTAssertNotEqual(session.intensity, .max)
        XCTAssertNotEqual(session.intensity, .high)
    }

    func testLifestyleQoLIsTheSameScoreLifePublished() async {
        let key = QualityOfLifeLivingStore.defaultsKey
        let previous = UserDefaults.standard.data(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let score = QualityOfLifeCalculator.score(
            from: QualityOfLifeInputs(sleepHours: 8, steps: 8_000)
        )
        QualityOfLifeLivingStore.publish(score, persona: .balanced)
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "what's my quality of life",
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertTrue(
            reply.message.contains("\(score.overall)/100"),
            "ARIA must speak Life's snapshot, not a second grade: \(reply.message)"
        )
        XCTAssertTrue(
            reply.message.lowercased().contains("lifestyle qol")
                || reply.message.lowercased().contains("same grade"),
            reply.message
        )
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    func testLivingCharacterQuestionAnswersFromLocalPersona() async {
        let personaKey = QualityOfLifeLivingStore.personaKey
        let previous = UserDefaults.standard.data(forKey: personaKey)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: personaKey)
            } else {
                UserDefaults.standard.removeObject(forKey: personaKey)
            }
        }
        QualityOfLifeLivingStore.savePersona(QualityOfLifePersona(
            archetype: .homebody,
            nutritionRelationship: "fuel",
            eatingRhythm: .light,
            movementPreference: .cardio,
            hobbies: [.cooking, .reading]
        ))
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "what do you know about me",
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertTrue(reply.message.localizedCaseInsensitiveContains("homebody"), reply.message)
        XCTAssertTrue(reply.message.localizedCaseInsensitiveContains("cardio"), reply.message)
        XCTAssertTrue(
            reply.message.localizedCaseInsensitiveContains("on-device")
                || reply.message.localizedCaseInsensitiveContains("model"),
            reply.message
        )
        XCTAssertFalse(reply.message.localizedCaseInsensitiveContains("uncle"))
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    func testCopyPastedPromptGetsAUniqueReply() async {
        let varietyKey = AriaReplyVariety.defaultsKey
        let varietyPrevious = UserDefaults.standard.data(forKey: varietyKey)
        let qolKey = QualityOfLifeLivingStore.defaultsKey
        let qolPrevious = UserDefaults.standard.data(forKey: qolKey)
        defer {
            if let varietyPrevious {
                UserDefaults.standard.set(varietyPrevious, forKey: varietyKey)
            } else {
                UserDefaults.standard.removeObject(forKey: varietyKey)
            }
            if let qolPrevious {
                UserDefaults.standard.set(qolPrevious, forKey: qolKey)
            } else {
                UserDefaults.standard.removeObject(forKey: qolKey)
            }
        }
        AriaReplyVariety.reset()
        let score = QualityOfLifeCalculator.score(
            from: QualityOfLifeInputs(sleepHours: 8, steps: 8_000)
        )
        QualityOfLifeLivingStore.publish(score, persona: .balanced)
        let store = makeStore()
        let prompt = "what's my quality of life"
        let first = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        let pasted = "what’s my  quality of life\n"
        let second = await AriaDummyOrchestrator.reply(
            text: pasted,
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertNotEqual(
            first.message,
            second.message,
            "copy-paste must not reprint the last ARIA line"
        )
        XCTAssertTrue(first.message.contains("\(score.overall)/100"), first.message)
        XCTAssertTrue(second.message.contains("\(score.overall)/100"), second.message)
        XCTAssertTrue(AriaPromptCorrelation.correlates(reply: first.message, toPrompt: prompt))
        XCTAssertTrue(AriaPromptCorrelation.correlates(reply: second.message, toPrompt: prompt))

        let wear = "what tuxedo should I wear to a wedding"
        let tuxA = await AriaDummyOrchestrator.reply(
            text: wear,
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        let tuxB = await AriaDummyOrchestrator.reply(
            text: wear,
            store: store,
            agent: .lifestyle,
            agents: ["lifestyle"]
        )
        XCTAssertNotEqual(tuxA.message, tuxB.message, tuxA.message + " vs " + tuxB.message)
        XCTAssertTrue(AriaPromptCorrelation.correlates(reply: tuxA.message, toPrompt: wear))
        XCTAssertTrue(AriaPromptCorrelation.correlates(reply: tuxB.message, toPrompt: wear))
    }

    /// `makeStore()` starts with `sleepData: []` and `dailyMetrics.totalSleep
    /// == 0` -- no sleep sample at all, not a known-but-average night. Before
    /// this fix, `AriaVoiceEngine.sleepBeats()` shared its `.unknown` band
    /// with `.ok`, so a night that was never actually read got the same
    /// "Middling night... Nothing alarming" line as a real, average one --
    /// ARIA reporting a read on data it never pulled.
    func testAskingAboutSleepWithNoDataIsHonestNotFabricated() async {
        let varietyKey = AriaReplyVariety.defaultsKey
        let varietyPrevious = UserDefaults.standard.data(forKey: varietyKey)
        defer {
            if let varietyPrevious {
                UserDefaults.standard.set(varietyPrevious, forKey: varietyKey)
            } else {
                UserDefaults.standard.removeObject(forKey: varietyKey)
            }
        }
        AriaReplyVariety.reset()

        let store = makeStore()
        XCTAssertTrue(store.health.sleepData.isEmpty)
        XCTAssertEqual(store.health.dailyMetrics.totalSleep, 0)

        let reply = await AriaDummyOrchestrator.reply(
            text: "show me my sleep",
            store: store,
            agent: .sleep,
            agents: ["sleep"]
        )
        let lower = reply.message.lowercased()
        let fabricatedReadout = ["middling night", "nothing alarming", "serviceable", "fine, not elite"]
        for phrase in fabricatedReadout {
            XCTAssertFalse(
                lower.contains(phrase),
                "must not fabricate a read on a night with no sleep sample: \(reply.message)"
            )
        }
        // Empty-night copy is variety-picked and already refuses a fabricated
        // readout. One line says the night isn't on the board; another says
        // it isn't here and that ARIA is not inventing it. Both are honest.
        let honestGap = [
            "don't have", "no sleep sample", "nothing's synced", "pending sync",
            "isn't on the board", "isn’t on the board", "not on the board",
            "isn't here", "isn’t here", "no inventing", "what's already here",
            "what’s already here", "missing sleep data",
        ]
        XCTAssertTrue(
            honestGap.contains { lower.contains($0) },
            "must say plainly that there is no sleep data yet: \(reply.message)"
        )
    }

    func testReplyStaysOnThePromptNotThePinnedWorkout() async {
        let key = QualityOfLifeLivingStore.defaultsKey
        let previous = UserDefaults.standard.data(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let score = QualityOfLifeCalculator.score(
            from: QualityOfLifeInputs(sleepHours: 7.5, steps: 9_000)
        )
        QualityOfLifeLivingStore.publish(score, persona: .balanced)
        let store = makeStore()
        let qol = await AriaDummyOrchestrator.reply(
            text: "what's my quality of life",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        XCTAssertTrue(qol.message.contains("\(score.overall)/100"), qol.message)
        XCTAssertFalse(qol.message.lowercased().contains("squat"))
        XCTAssertNil(qol.richCard)

        let tuxedo = await AriaDummyOrchestrator.reply(
            text: "what tuxedo should I wear to a wedding",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let tuxLower = tuxedo.message.lowercased()
        XCTAssertTrue(
            tuxLower.contains("tux") || tuxLower.contains("suit") || tuxLower.contains("wedding"),
            tuxedo.message
        )
        XCTAssertFalse(tuxLower.contains("squat"))
        XCTAssertTrue(
            AriaPromptCorrelation.correlates(
                reply: tuxedo.message,
                toPrompt: "what tuxedo should I wear to a wedding"
            )
        )
    }

    func testSpokenWeddingReshapesTrainingWithoutASecondQoL() async {
        defer { AriaContextStore.shared.applyCalendarIngestTags([]) }
        AriaContextStore.shared.applyCalendarIngestTags([])
        let store = makeStore()
        let reply = await AriaDummyOrchestrator.reply(
            text: "I have a wedding in 2 weeks — what should I train",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        let lower = reply.message.lowercased()
        XCTAssertTrue(
            lower.contains("wedding") || lower.contains("suit") || lower.contains("progressive"),
            "spoken wedding must reshape the session: \(reply.message)"
        )
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    func testScheduleGoalPersistsFromChatAndStaysOnPrompt() async {
        ScheduleGoalStore.clear()
        let ledgerKey = AriaKnowledgeLedgerStore.defaultsKey
        let previousLedger = UserDefaults.standard.data(forKey: ledgerKey)
        defer {
            ScheduleGoalStore.clear()
            if let previousLedger {
                UserDefaults.standard.set(previousLedger, forKey: ledgerKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ledgerKey)
            }
        }
        let store = makeStore()
        let prompt = "I need to be up at 6am starting Monday"
        let reply = await AriaDummyOrchestrator.reply(
            text: prompt,
            store: store,
            agent: .sleep,
            agents: ["sleep"]
        )
        XCTAssertEqual(ScheduleGoalStore.load()?.targetWakeHour, 6.0)
        XCTAssertTrue(reply.message.lowercased().contains("up at"), reply.message)
        XCTAssertTrue(AriaPromptCorrelation.correlates(reply: reply.message, toPrompt: prompt), reply.message)
        XCTAssertTrue(
            AriaKnowledgeLedgerStore.load().latestSummary(kind: "schedule_goal")?.contains("6") == true
        )
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    /// Dummy praise/coach lines must not dump HRV/bpm vitals or use flat praise.
    /// Driven from the tip `FakeHealthPack` fixture (seed 41, stressed) that #264
    /// already uses for lifestyle-tag reads.
    func testOrdinaryPraiseAndCoachLinesStayOffVitalsAndFlatPraise() async throws {
        let varietyKey = AriaReplyVariety.defaultsKey
        let varietyPrevious = UserDefaults.standard.data(forKey: varietyKey)
        let previousTags = AriaContextStore.shared.context.lifestyleTags
        defer {
            if let varietyPrevious {
                UserDefaults.standard.set(varietyPrevious, forKey: varietyKey)
            } else {
                UserDefaults.standard.removeObject(forKey: varietyKey)
            }
            AriaContextStore.shared.context.lifestyleTags = previousTags
        }
        AriaReplyVariety.reset()

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Generated today: a pack pinned to a past date has no "last night".
        let now = Date()
        let pack = FakeHealthPack.generate(now: now, calendar: calendar, seed: 41, persona: "stressed")
        let today = try XCTUnwrap(pack.today)

        let store = makeStore()
        store.apply(pack)
        XCTAssertGreaterThan(store.health.dailyMetrics.hrv, 0, "tip pack must carry HRV so a dump is detectable")
        XCTAssertGreaterThan(store.health.dailyMetrics.restingHR, 0, "tip pack must carry resting HR so a bpm dump is detectable")
        XCTAssertEqual(store.health.dailyMetrics.hrv, today.hrvMs)
        XCTAssertEqual(store.health.dailyMetrics.restingHR, today.restingHR)

        let fixtures: [(text: String, agent: AriaCoachAgent, agents: [String])] = [
            ("How did I sleep last night?", .sleep, ["sleep"]),
            ("What should I train today?", .workout, ["workout"]),
            ("I slept badly — what should I train and eat?", .workout, ["sleep", "workout", "lifestyle"]),
            ("ok what should I train then", .workout, ["workout"]),
            ("hype me up", .aria, ["aria"]),
        ]

        var previousReply = ""
        for fixture in fixtures {
            let reply = await AriaDummyOrchestrator.reply(
                text: fixture.text,
                store: store,
                agent: fixture.agent,
                agents: fixture.agents
            )
            assertDummySpeakQuality(reply.message, prompt: fixture.text)
            if let prose = reply.proseSummary {
                assertDummySpeakQuality(prose, prompt: fixture.text)
            }
            // Production `AppStore.sendMessage` files the user turn before Dummy
            // replies. Keep that transcript so sleep → train is a thread, not
            // five one-shot hype lines (Python `prior_turns` / memory-hole gate).
            store.chat.chatMessages.append(ChatMessage(
                id: UUID().uuidString,
                role: .user,
                content: fixture.text,
                timestamp: Date()
            ))
            store.chat.chatMessages.append(ChatMessage(
                id: UUID().uuidString,
                role: .trainer,
                content: reply.message,
                timestamp: Date()
            ))
            if fixture.text == "ok what should I train then" {
                let lower = reply.message.lowercased()
                XCTAssertNotEqual(previousReply, reply.message, "follow-up must not reprint the sleep turn")
                XCTAssertTrue(
                    lower.contains("night") || lower.contains("sleep") || lower.contains("slept") || lower.contains("rest"),
                    "sleep→train must keep the night on the thread: \(reply.message)"
                )
            }
            previousReply = reply.message
        }

        store.workout.todayWorkout = WorkoutPlan(
            id: "t-follow",
            name: "Upper Calisthenics",
            type: .strength,
            duration: 40,
            intensity: .high,
            exercises: [
                Exercise(id: "e1", name: "Push-Up", sets: 3, reps: "10", weight: nil, restSeconds: 60, notes: nil)
            ]
        )
        let easier = await AriaDummyOrchestrator.reply(
            text: "make it easier",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        assertDummySpeakQuality(easier.message, prompt: "make it easier")
        XCTAssertTrue(
            easier.message.lowercased().contains("scaled")
                || easier.message.lowercased().contains("moderate")
                || easier.message.lowercased().contains("easier"),
            easier.message
        )
    }

    /// Python `GateFixturesFailOnBadSpeak` plus Iris `_strip_sleep_stage_pct`:
    /// stage-% dumps are stripped in-place; the rest of the sentence stays.
    func testSanitizeSpeakMirrorsPythonVitalsAndCheerGates() {
        let dumps = [
            "Readiness 96/100 · HRV 52 ms · RHR 58 bpm — band: Silver.",
            "Player status 70/100 · HRV 52. S-Rank.",
            "HRV is 12% under baseline — keep today easy.",
        ]
        for text in dumps {
            let clean = AriaDummyOrchestrator.sanitizeSpeak(text)
            let lower = clean.lowercased()
            XCTAssertFalse(lower.contains("hrv"), "still leaking HRV from '\(text)': \(clean)")
            XCTAssertFalse(lower.contains("bpm"), "still leaking bpm from '\(text)': \(clean)")
            XCTAssertFalse(clean.isEmpty, text)
        }

        let mixed = "You rebuilt last night. Deep sleep at 19% is in a healthy band. Keep today kind."
        let stripped = AriaDummyOrchestrator.sanitizeSpeak(mixed)
        let strippedLow = stripped.lowercased()
        XCTAssertTrue(strippedLow.contains("rebuilt") || strippedLow.contains("keep today kind"), stripped)
        XCTAssertFalse(strippedLow.contains("deep sleep at"), stripped)
        XCTAssertFalse(strippedLow.contains("healthy band"), stripped)
        XCTAssertFalse(strippedLow.contains("%"), stripped)

        for stageDump in [
            "REM is light at 12%. Keep today kind.",
            "Light sleep at 61%. Keep today kind.",
            "Deep sleep at 21% is in a healthy band. Let's not chase a hero day.",
        ] {
            let clean = AriaDummyOrchestrator.sanitizeSpeak(stageDump)
            let lower = clean.lowercased()
            XCTAssertFalse(lower.contains("sleep at"), "stage % leftover: \(clean)")
            XCTAssertFalse(lower.contains("rem is light at"), clean)
            XCTAssertFalse(lower.contains("%"), clean)
            XCTAssertTrue(
                lower.contains("keep today") || lower.contains("hero") || lower.contains("with you"),
                "strip should keep the friend clause: \(clean)"
            )
        }

        // Data-driven receipts are minutes, not stage-%. Fused `_VITALS_SPEAK`
        // does not ban them; don't over-scrub vs Mira's contract.
        let receipt = "For the record: 7.2 hours, 40 min deep."
        XCTAssertEqual(AriaDummyOrchestrator.sanitizeSpeak(receipt), receipt)

        let friend = "Cap it at fifteen minutes and keep the quality high."
        XCTAssertEqual(AriaDummyOrchestrator.sanitizeSpeak(friend), friend)

        let cheers = [
            "You're crushing it!",
            "You got this.",
            "You've got this.",
            "You're killing it. Beast mode.",
            "Great job — so proud of you.",
        ]
        for text in cheers {
            let clean = AriaDummyOrchestrator.sanitizeSpeak(text)
            assertDummySpeakQuality(clean, prompt: "sanitizer:\(text)")
            XCTAssertFalse(clean.lowercased().contains("beast mode"), clean)
            XCTAssertFalse(clean.lowercased().contains("killing it"), clean)
            XCTAssertFalse(clean.lowercased().contains("great job"), clean)
        }
    }

    func testThemedDummyTrainSpeakStillScrubsHRV() async throws {
        let varietyKey = AriaReplyVariety.defaultsKey
        let varietyPrevious = UserDefaults.standard.data(forKey: varietyKey)
        let previousTags = AriaContextStore.shared.context.lifestyleTags
        defer {
            if let varietyPrevious {
                UserDefaults.standard.set(varietyPrevious, forKey: varietyKey)
            } else {
                UserDefaults.standard.removeObject(forKey: varietyKey)
            }
            AriaContextStore.shared.context.lifestyleTags = previousTags
        }
        AriaReplyVariety.reset()
        let store = try makeStressedPackStore()
        store.profile.userProfile.trainingTheme = .soloLeveling
        store.profile.userProfile.coachingStyle = .dataDriven
        let reply = await AriaDummyOrchestrator.reply(
            text: "What should I train today?",
            store: store,
            agent: .workout,
            agents: ["workout"]
        )
        assertDummySpeakQuality(reply.message, prompt: "themed train")
        XCTAssertFalse(AriaDummyOrchestrator.usesOffDeviceLLM)
    }

    private func assertDummySpeakQuality(_ text: String, prompt: String, file: StaticString = #filePath, line: UInt = #line) {
        let lower = text.lowercased()
        XCTAssertFalse(
            lower.contains("hrv"),
            "Dummy must not dump HRV in ordinary praise/coach lines for '\(prompt)': \(text)",
            file: file,
            line: line
        )
        XCTAssertFalse(
            lower.contains("bpm"),
            "Dummy must not dump bpm-style vitals in ordinary praise/coach lines for '\(prompt)': \(text)",
            file: file,
            line: line
        )
        XCTAssertNil(
            text.range(of: #"\b(?:deep|rem|light)\s+sleep\s+at\s+\d"#, options: .regularExpression),
            "Dummy must not dump sleep-stage % for '\(prompt)': \(text)",
            file: file,
            line: line
        )
        XCTAssertNil(
            text.range(of: #"\brem\s+is\s+light\s+at\s+\d"#, options: .regularExpression),
            "Dummy must not dump REM-is-light % for '\(prompt)': \(text)",
            file: file,
            line: line
        )
        let bannedCheer = [
            "crushing it",
            "you got this",
            "you're killing it",
            "great job",
            "beast mode",
            "so proud",
        ]
        for phrase in bannedCheer {
            XCTAssertFalse(
                lower.contains(phrase),
                "Dummy must not use flat praise '\(phrase)' for '\(prompt)': \(text)",
                file: file,
                line: line
            )
        }
    }

    private func makeStressedPackStore() throws -> AppStore {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Generated today: a pack pinned to a past date has no "last night".
        let now = Date()
        let pack = FakeHealthPack.generate(now: now, calendar: calendar, seed: 41, persona: "stressed")
        let store = makeStore()
        store.apply(pack)
        return store
    }

    // MARK: - Situation verdict (perception)

    func testSickTurnRestsInsteadOfBuildingASession() async {
        AriaReplyVariety.reset()
        defer { AriaReplyVariety.reset() }
        let store = makeStore()
        store.health.dailyMetrics.totalSleep = 450
        store.workout.todayWorkout = nil
        let reply = await AriaDummyOrchestrator.reply(
            text: "I have a fever, can I still train today?",
            store: store,
            agent: .workout,
            agents: ["workout"],
            replay: true
        )
        let situation = AriaDummyOrchestrator.lastSituation
        XCTAssertEqual(situation?.posture, .rest)
        XCTAssertTrue(reply.message.contains("rest and fluids"), reply.message)
        XCTAssertNil(store.workout.todayWorkout, "a sick turn must not put a session on the board")
        XCTAssertTrue(reply.confidenceReason?.contains("situation · rest") ?? false)
        // Under XCTest the Scout dummy runs offline: cited, deterministic, no network.
        let evidence = AriaDummyOrchestrator.lastEvidence
        XCTAssertEqual(evidence?.via, .scout)
        XCTAssertEqual(evidence?.scoutMode, "offline")
        XCTAssertEqual(evidence?.sources.first?.host, "medlineplus.gov")
        XCTAssertTrue(reply.message.contains("From medlineplus.gov:"), reply.message)
    }

    func testFeelsGreatOnAShortNightCapsTheCeiling() async {
        AriaReplyVariety.reset()
        defer { AriaReplyVariety.reset() }
        let store = makeStore()
        store.health.dailyMetrics.totalSleep = 300
        store.health.readiness.overall = 45
        let reply = await AriaDummyOrchestrator.reply(
            text: "I feel great, let's go hard on leg day",
            store: store,
            agent: .workout,
            agents: ["workout"],
            replay: true
        )
        let situation = AriaDummyOrchestrator.lastSituation
        XCTAssertEqual(situation?.posture, .protect)
        XCTAssertTrue(situation?.decisions.keepLight ?? false)
        if let workout = store.workout.todayWorkout {
            XCTAssertNotEqual(workout.intensity, .max)
            XCTAssertNotEqual(workout.intensity, .high)
        }
        XCTAssertFalse(reply.message.isEmpty)
    }

    func testRedFlagRefersOutBeforeAnyPlan() async {
        let store = makeStore()
        store.workout.todayWorkout = nil
        let reply = await AriaDummyOrchestrator.reply(
            // Guidance already refers chest pain; perception covers the gaps.
            text: "shortness of breath when I run, should I keep training?",
            store: store,
            agent: .workout,
            agents: ["workout"],
            replay: true
        )
        XCTAssertTrue(reply.message.contains("clinician"), reply.message)
        XCTAssertNil(store.workout.todayWorkout)
    }

    func testAgreeDropsPushesButKeepsTheLedger() {
        let read = AriaSituation.perceive(AriaSituationInput(prompt: "I have a fever, can I train?", sleepHours: 7.5, readiness: 80))
        let text = "Today can handle real work. Sleep did its job.\n\nOn the board:\n• Push-up — 3 × 10"
        let out = AriaDummyOrchestrator.agree(text, with: read)
        XCTAssertTrue(out.hasPrefix("You're sick"), out)
        XCTAssertFalse(out.contains("real work"))
        XCTAssertTrue(out.contains("Sleep did its job."))
        XCTAssertTrue(out.contains("• Push-up — 3 × 10"), "ledger bullets are never filtered")
    }

    func testPerceptionInputScrubsKnownNames() {
        let store = makeStore()
        let input = AriaDummyPerception.input(
            prompt: "Sam here — how much protein should I eat?",
            store: store,
            grounding: .empty,
            life: store.makeTrainerContext().lifeRead,
            environment: nil
        )
        XCTAssertTrue(input.privateTerms.contains("Sam"))
        let read = AriaSituation.perceive(input)
        XCTAssertFalse(read.research.first?.query.contains("sam") ?? true)
    }

    private func makeStore() -> AppStore {
        let store = AppStore()
        store.chat.chatMessages = []
        store.workout.todayWorkout = nil
        store.profile.userProfile = UserProfile(
            name: "Sam",
            gender: .male,
            fitnessGoals: [.buildMuscle],
            experienceLevel: .intermediate,
            preferredWorkouts: [.strength],
            coachingStyle: .balanced,
            connectedDevices: [],
            weeklySchedule: [1, 3, 5],
            trainingEquipment: .commercialGym
        )
        store.health.readiness = ReadinessData(
            overall: 70,
            sleepQuality: 70,
            recoveryScore: 70,
            stressLevel: 30,
            energyBank: 70
        )
        return store
    }

    func testBaselineCrossingSpeaksThenStops() async {
        AriaDummyOrchestrator.resetBaselineConversation()
        defer { AriaDummyOrchestrator.resetBaselineConversation() }
        let store = makeStore()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 8))!
        func stamp(_ daysAgo: Int) -> Date {
            calendar.date(byAdding: .day, value: -daysAgo, to: today)!
        }
        var days = (1...8).map { BaselineReadiness.Day(day: stamp($0), hrvMs: 50) }
        days.append(BaselineReadiness.Day(day: today, hrvMs: 28))
        let readiness = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        store.health.baselinePicture = BaselinePicture(
            readiness: readiness,
            habit: BaselineHabitGoal.suggest(activeDays: [], earliestRecord: nil, today: today, calendar: calendar),
            timeSlot: HabitTimeSlotter.suggest(timestamps: [], calendar: calendar)
        )
        let opening = AriaDummyOrchestrator.baselineStanceLine(for: store)
        XCTAssertTrue(opening?.localizedCaseInsensitiveContains("heart rate variability") == true)
        XCTAssertFalse(opening?.localizedCaseInsensitiveContains("recovery") == true)
        XCTAssertFalse(AriaCoachSpeechGuard.containsBanned(opening ?? ""))
        let follow = AriaDummyOrchestrator.baselineStanceLine(for: store)
        let close = AriaDummyOrchestrator.baselineStanceLine(for: store)
        XCTAssertTrue(close?.localizedCaseInsensitiveContains("stay quiet") == true)
        let after = AriaDummyOrchestrator.baselineStanceLine(for: store)
        XCTAssertEqual(after, close)
        XCTAssertNotEqual(follow, opening)

        AriaDummyOrchestrator.resetBaselineConversation()
        let reply = await AriaDummyOrchestrator.reply(
            text: "How is my readiness",
            store: store,
            agent: .recovery,
            agents: ["recovery"],
            replay: true
        )
        XCTAssertTrue(reply.message.localizedCaseInsensitiveContains("heart rate variability"))
        XCTAssertFalse(AriaCoachSpeechGuard.containsBanned(opening ?? ""))
    }

    func testGeneralQuestionsGetGroundedCoachingInsteadOfDeflection() async {
        let store = AppStore()
        let prompts = [
            "How do I build consistency?",
            "What should I do today?",
            "I feel pretty overwhelmed with work",
            "How does creatine fit into my routine?",
            "Can you help me think through my week?",
        ]
        let deflections = [
            "lost the thread",
            "bounced off my antenna",
            "cleaner ask",
            "need a bit more context",
        ]
        for prompt in prompts {
            let reply = await AriaDummyOrchestrator.reply(
                text: prompt,
                store: store,
                agent: .lifestyle,
                replay: true
            )
            let lower = reply.message.lowercased()
            XCTAssertFalse(reply.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, prompt)
            for phrase in deflections {
                XCTAssertFalse(lower.contains(phrase), "Deflected on '\(prompt)': \(reply.message)")
            }
        }
    }
}
#endif

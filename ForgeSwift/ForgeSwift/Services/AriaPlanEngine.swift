import Foundation
import ForgeCore

// MARK: - Plan result

struct AriaPlanResult {
    let theme: AriaTrainingTheme
    let readiness: Int
    let narrative: String
    let richCard: RichCardData
    let workoutPlan: WorkoutPlan
    let suggestedActions: [String]
    /// When true, caller should persist `theme` on the user profile / context tags.
    let shouldPersistTheme: Bool
}

// MARK: - Aria Plan Engine

/// Dynamic training-plan builder. Blends readiness, goals, equipment, constraints,
/// and narrative theme (e.g. Solo Leveling daily quests) into a concrete session.
enum AriaPlanEngine {

    // MARK: Public API

    static func evaluate(
        input: String,
        context: TrainerContext
    ) -> AriaPlanResult {
        let theme = AriaThemeResolver.resolve(
            input: input,
            preferred: context.userProfile.trainingTheme,
            lifestyleTags: context.lifestyleTags,
            freeTimeTags: context.userProfile.interestTags
        )
        let shouldPersist =
            AriaThemeResolver.detect(in: input) != nil
            || AriaThemeResolver.isThemePreferenceLock(input)

        // Programming readiness softens expected cycle-related dips so ARIA stays accurate.
        let readiness = context.programmingReadiness
        var band = readinessBand(readiness)
        let goals = context.userProfile.fitnessGoals
        let equipment = context.userProfile.trainingEquipment
        let experience = context.userProfile.experienceLevel
        let guidanceOnly = context.constraints.contains { $0.contains("guidance_only") }
            || context.constraints.contains { $0.hasPrefix("condition:") }

        // Cycle recovery bias can step the band down one level (never up past recover).
        if let cycle = context.cycleSnapshot,
           cycle.trackingEnabled,
           cycle.recommendRecoveryBias {
            band = stepDown(band)
        }

        // Medication context mutates training for this person — never a prescription.
        if context.medicationLayer.shouldSoftenTraining {
            band = stepDown(band)
        }

        var session = buildSession(
            theme: theme,
            band: band,
            goals: goals,
            equipment: equipment,
            experience: experience,
            guidanceOnly: guidanceOnly
        )
        if let living = QualityOfLifePersona.livingDecisionNote(from: context.lifestyleTags) {
            session = SessionBlueprint(
                title: session.title,
                duration: session.duration,
                intensity: session.intensity,
                workoutType: session.workoutType,
                moves: session.moves,
                flavorLine: living + " " + session.flavorLine
            )
        }

        // Cycle phase never leaves Cycle Health. Workout title stays generic
        // (e.g. "Controlled gym", not "Controlled gym · Ovulation"). The
        // training bias from cycle is applied via `band = stepDown` above, and
        // the full coaching prescription stays inside MenstrualHealthView.
        // No phase label is appended here.

        // Medication never appears in the plan the person reads.

        // Library body-map: “bicep day” / “calf work” swaps in catalog moves
        // for that muscle instead of a generic theme template.
        if let muscle = TargetMuscle.mentioned(in: input) {
            session = overlayLibraryMuscle(muscle, onto: session, equipment: equipment)
        } else if let historyMuscle = complementaryMuscle(from: context.workoutHistory) {
            // Auto-balance: if you hit legs yesterday, today is chest & abs — not another
            // generic "Controlled gym". Controlled tempo still, but intelligent split.
            let complement = overlayLibraryMuscle(historyMuscle.primary, onto: session, equipment: equipment)
            // Keep controlled tempo framing, but title reflects the intelligent swap.
            session = SessionBlueprint(
                title: complement.title,
                duration: complement.duration,
                intensity: complement.intensity,
                workoutType: complement.workoutType,
                moves: complement.moves,
                flavorLine: "You hit \(historyMuscle.priorLabel) yesterday — today is \(historyMuscle.nextLabel) (controlled tempo \(historyMuscle.tempo)). " + complement.flavorLine
            )
        }

        session = applyDeclaredSafety(session, context: context, input: input)
        session = applyCycleLoad(session, cycle: context.cycleSnapshot)

        let narrative = buildNarrative(
            theme: theme,
            context: context,
            session: session,
            band: band,
            guidanceOnly: guidanceOnly,
            input: input
        )

        let exercises = session.moves.map { move in
            Exercise(
                id: UUID().uuidString,
                name: move.name,
                sets: move.sets,
                reps: move.reps,
                weight: nil,
                restSeconds: move.restSeconds,
                notes: move.note
            )
        }

        let plan = WorkoutPlan(
            id: "aria-\(theme.rawValue)-\(band.rawValue)-\(Int(Date().timeIntervalSince1970))",
            name: session.title,
            type: session.workoutType,
            duration: session.duration,
            intensity: session.intensity,
            exercises: exercises
        )

        let card = RichCardData(
            type: .workoutPlan,
            workoutName: session.title,
            workoutDuration: session.duration,
            workoutExercises: session.moves.map {
                RichCardExercise(name: $0.name, sets: $0.sets, reps: $0.reps)
            }
        )

        let actions = suggestedActions(theme: theme, band: band, guidanceOnly: guidanceOnly)

        return AriaPlanResult(
            theme: theme,
            readiness: readiness,
            narrative: narrative,
            richCard: card,
            workoutPlan: plan,
            suggestedActions: actions,
            shouldPersistTheme: shouldPersist && theme != .classic
        )
    }

    // MARK: Bands

    enum ReadinessBand: String {
        case peak, solid, moderate, recover
    }

    /// Plan bands. Peak is reserved for a perfect read; most good days plan
    /// as Solid. Mirrored by WorkoutView's board notes, AppStore's
    /// recommendedIntensity, AriaVoiceEngine's why-line and the backend's
    /// scoring.workout_recommendation; change them together.
    static let peakFloor = 100
    static let solidFloor = 85
    static let moderateFloor = 70

    private static func readinessBand(_ score: Int) -> ReadinessBand {
        if score >= peakFloor { return .peak }
        if score >= solidFloor { return .solid }
        if score >= moderateFloor { return .moderate }
        return .recover
    }

    private static func stepDown(_ band: ReadinessBand) -> ReadinessBand {
        switch band {
        case .peak: return .solid
        case .solid: return .moderate
        case .moderate: return .recover
        case .recover: return .recover
        }
    }

    // MARK: Session model

    private struct Move {
        let name: String
        let sets: Int
        let reps: String
        let restSeconds: Int
        let note: String?
    }

    private struct SessionBlueprint {
        let title: String
        let duration: Int
        let intensity: WorkoutIntensity
        let workoutType: WorkoutType
        let moves: [Move]
        let flavorLine: String
    }

    /// Declared-condition rules run before ARIA speaks. Never guesses.
    private static func applyDeclaredSafety(
        _ session: SessionBlueprint,
        context: TrainerContext,
        input: String = ""
    ) -> SessionBlueprint {
        let sleepHours = SleepData.lastNight(in: context.sleepData)?.totalHours
            ?? (context.dailyMetrics.totalSleep > 0 ? Double(context.dailyMetrics.totalSleep) / 60.0 : nil)
        let heat = context.lifestyleTags.contains {
            $0.lowercased().contains("heat") || $0.lowercased().contains("hot_day")
        }
        let inputAsksBlocked = ForgeConditionSafety.isSoloSwimOrClimb(input)
            || ForgeConditionAdaptation.isSoloHighRisk(input)
        var moveNames = session.moves.map(\.name)
        if inputAsksBlocked {
            moveNames.append(input)
        }
        let decision = ForgeConditionSafety.decide(
            .init(
                declared: context.userProfile.lifestyleProfile.healthConstraints,
                sleepHours: sleepHours,
                heatRisk: heat,
                moveNames: moveNames
            )
        )
        guard decision.applied else { return session }
        var replaceIndex = 0
        var moves: [Move] = []
        for move in session.moves {
            if decision.blockedMoves.contains(move.name)
                || ForgeConditionSafety.isSoloSwimOrClimb(move.name)
                || (inputAsksBlocked && ForgeConditionAdaptation.isSoloHighRisk(move.name)) {
                if replaceIndex < decision.replacements.count {
                    let name = decision.replacements[replaceIndex]
                    replaceIndex += 1
                    moves.append(
                        Move(
                            name: name,
                            sets: move.sets,
                            reps: move.reps,
                            restSeconds: move.restSeconds,
                            note: decision.changeNote
                        )
                    )
                }
            } else {
                moves.append(move)
            }
        }
        if inputAsksBlocked, replaceIndex == 0, let swap = decision.replacements.first {
            moves.insert(
                Move(
                    name: swap,
                    sets: 3,
                    reps: "8-10",
                    restSeconds: 90,
                    note: decision.changeNote
                ),
                at: 0
            )
            replaceIndex += 1
        }
        if moves.isEmpty {
            moves = [
                Move(
                    name: "Easy floor strength",
                    sets: 3,
                    reps: "8-10",
                    restSeconds: 90,
                    note: decision.changeNote
                )
            ]
        }
        let flavor = ForgeConditionSafety.sanitize(
            [session.flavorLine, decision.changeNote]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        )
        let intensity: WorkoutIntensity = {
            if session.intensity == .max || session.intensity == .high {
                return .moderate
            }
            return session.intensity
        }()
        return SessionBlueprint(
            title: session.title,
            duration: session.duration,
            intensity: intensity,
            workoutType: session.workoutType,
            moves: moves,
            flavorLine: flavor
        )
    }

    /// Cycle confidence changes sets and duration. The title stays generic.
    private static func applyCycleLoad(
        _ session: SessionBlueprint,
        cycle: MenstrualCycleSnapshot?
    ) -> SessionBlueprint {
        guard let cycle, cycle.trackingEnabled else { return session }
        let scale = MenstrualCycleEngine.coachingScale(for: cycle)
        guard scale.volumeMultiplier != 1 || !scale.boardNote.isEmpty else { return session }
        let moves = session.moves.map { move in
            Move(
                name: move.name,
                sets: scale.scaledCount(move.sets),
                reps: move.reps,
                restSeconds: move.restSeconds,
                note: move.note
            )
        }
        var intensity = session.intensity
        if scale.intensityMultiplier <= 0.9, intensity == .max || intensity == .high {
            intensity = .moderate
        }
        let flavor = [session.flavorLine, scale.boardNote]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return SessionBlueprint(
            title: session.title,
            duration: max(12, scale.scaledCount(session.duration)),
            intensity: intensity,
            workoutType: session.workoutType,
            moves: moves,
            flavorLine: flavor
        )
    }

    private static func buildSession(
        theme: AriaTrainingTheme,
        band: ReadinessBand,
        goals: [UserFitnessGoal],
        equipment: TrainingEquipment,
        experience: ExperienceLevel,
        guidanceOnly: Bool
    ) -> SessionBlueprint {
        // Guidance-only: always cap intensity and favor controlled patterns.
        let effectiveBand: ReadinessBand = guidanceOnly && (band == .peak || band == .solid)
            ? .moderate
            : band

        switch theme {
        case .soloLeveling:
            return soloLevelingSession(band: effectiveBand, goals: goals, equipment: equipment, experience: experience)
        case .demonSlayer:
            return demonSlayerSession(band: effectiveBand, equipment: equipment)
        case .onePiece:
            return onePieceSession(band: effectiveBand, equipment: equipment)
        case .martialArts:
            return martialArtsSession(band: effectiveBand, equipment: equipment)
        case .military:
            return militarySession(band: effectiveBand, equipment: equipment)
        case .superhero:
            return superheroSession(band: effectiveBand, equipment: equipment)
        case .athlete:
            return athleteSession(band: effectiveBand, goals: goals, equipment: equipment)
        case .classic:
            return classicSession(band: effectiveBand, goals: goals, equipment: equipment)
        }
    }

    private struct HistoryComplement {
        let primary: TargetMuscle
        let priorLabel: String
        let nextLabel: String
        let tempo: String
    }

    /// You hit legs yesterday → today is chest and abs. No more "Controlled gym" shit when we have a clear upper/lower signal.
    private static func complementaryMuscle(from history: [WorkoutHistory]) -> HistoryComplement? {
        guard let last = history.first else { return nil }
        let n = last.name.lowercased()
        let t = last.type
        // Normalize prior label for the sentence
        func legPrior() -> String { n.contains("leg") || n.contains("squat") || n.contains("quad") || n.contains("glute") ? "legs" : "lower body" }
        func tempo() -> String {
            switch last.intensity {
            case .high, .max: return "3-1-1"
            case .moderate: return "3-0-1"
            case .low: return "2-1-2"
            }
        }
        if n.contains("leg") || n.contains("squat") || n.contains("quad") || n.contains("glute") || n.contains("ham") || n.contains("lower") || t == .mobility && n.contains("leg") {
            return HistoryComplement(primary: .chest, priorLabel: legPrior(), nextLabel: "chest and abs", tempo: tempo())
        }
        if n.contains("chest") || n.contains("push") || n.contains("bench") || n.contains("press") && !n.contains("leg") {
            return HistoryComplement(primary: .quads, priorLabel: "chest", nextLabel: "legs and glutes", tempo: tempo())
        }
        if n.contains("pull") || n.contains("back") || n.contains("row") || n.contains("lat") {
            return HistoryComplement(primary: .chest, priorLabel: "back", nextLabel: "chest and arms", tempo: tempo())
        }
        if n.contains("hiit") || n.contains("cardio") || n.contains("conditioning") || t == .cardio || t == .hiit {
            return HistoryComplement(primary: .chest, priorLabel: "conditioning", nextLabel: "controlled strength — chest and abs", tempo: "3-1-1")
        }
        // Fallback: if last was push, do legs; if last was generic controlled gym (fullBody), do push
        if t == .strength {
            return HistoryComplement(primary: .chest, priorLabel: "upper body", nextLabel: "chest and abs", tempo: tempo())
        }
        return nil
    }

    /// Prefer library rows that actually train the tapped / named muscle.
    private static func overlayLibraryMuscle(
        _ muscle: TargetMuscle,
        onto session: SessionBlueprint,
        equipment: TrainingEquipment
    ) -> SessionBlueprint {
        let gear: GearType? = {
            switch equipment {
            case .bodyweight: return .bodyweight
            case .hotelGym: return .dumbbell
            case .homeGym, .commercialGym, .industrialGym, .crossfitBox, .other: return nil
            }
        }()
        var rows = ExerciseLibrary.filter(query: "", muscle: muscle, equipment: gear, pattern: nil)
        if rows.isEmpty {
            rows = ExerciseLibrary.filter(query: "", muscle: muscle, equipment: nil, pattern: nil)
        }
        let primary = rows.filter { $0.primary.contains(muscle) }
        let picks = Array((primary.isEmpty ? rows : primary).prefix(6))
        guard !picks.isEmpty else { return session }
        let moves = picks.map { def in
            Move(
                name: def.name,
                sets: def.defaultSets,
                reps: def.repRangeLabel,
                restSeconds: def.restSeconds,
                note: def.muscleSummary
            )
        }
        // "Calves" does not contain the letters "calf" (f → v). The plan
        // title has to echo the word the person said, the way "Biceps"
        // still contains "bicep".
        let titleMuscle = muscle == .calves ? "Calf" : muscle.label
        return SessionBlueprint(
            title: "\(titleMuscle) · \(session.title)",
            duration: session.duration,
            intensity: session.intensity,
            workoutType: session.workoutType,
            moves: moves,
            flavorLine: "Built from the library around \(muscle.label.lowercased()). \(session.flavorLine)"
        )
    }

    /// Open a whole body-region library (and an optional second — chest+abs).
    private static func overlayLibraryFocus(
        _ focus: NextSessionFocus.Suggestion,
        onto session: SessionBlueprint,
        equipment: TrainingEquipment
    ) -> SessionBlueprint {
        let gear: GearType? = {
            switch equipment {
            case .bodyweight: return .bodyweight
            case .hotelGym: return .dumbbell
            case .homeGym, .commercialGym, .industrialGym, .crossfitBox, .other: return nil
            }
        }()

        func picks(for region: TargetMuscle.Region, limit: Int) -> [ExerciseDefinition] {
            var rows = ExerciseLibrary.all.filter { $0.region == region }
            if let gear {
                let matched = rows.filter { $0.equipment == gear }
                if !matched.isEmpty { rows = matched }
            }
            let compounds = rows.filter(\.isCompound)
            let ordered = (compounds.isEmpty ? rows : compounds + rows.filter { !$0.isCompound })
            return Array(ordered.prefix(limit))
        }

        let count = max(2, min(8, focus.exerciseCount))
        let extraLimit = focus.extra == nil ? 0 : (count >= 5 ? 2 : 1)
        let primaryLimit = focus.extra == nil ? count : max(2, count - extraLimit)
        var defs = focus.title == "Full body"
            ? picks(for: .push, limit: max(1, count / 3))
                + picks(for: .pull, limit: max(1, count / 3))
                + picks(for: .legs, limit: max(1, count - 2 * max(1, count / 3)))
            : picks(for: focus.region, limit: primaryLimit)
        if let extra = focus.extra {
            defs += picks(for: extra, limit: extraLimit)
        }
        guard !defs.isEmpty else { return session }

        let moves = defs.map { def in
            Move(
                name: def.name,
                sets: def.defaultSets,
                reps: def.repRangeLabel,
                restSeconds: def.restSeconds,
                note: def.muscleSummary
            )
        }
        return SessionBlueprint(
            title: "\(focus.title) · \(session.title)",
            duration: session.duration,
            intensity: session.intensity,
            workoutType: session.workoutType,
            moves: moves,
            flavorLine: "\(focus.reason) \(session.flavorLine)"
        )
    }

    // MARK: - Solo Leveling

    /// Inspired by the System's daily quests + progressive hunter rank-up:
    /// calisthenics volume, compound strength, and a "gate" finisher when ready.
    private static func soloLevelingSession(
        band: ReadinessBand,
        goals: [UserFitnessGoal],
        equipment: TrainingEquipment,
        experience: ExperienceLevel
    ) -> SessionBlueprint {
        let bodyOnly = equipment == .bodyweight || equipment == .hotelGym
        let muscleBias = goals.contains(.buildMuscle) || goals.contains(.athleticPerformance)

        switch band {
        case .peak:
            let compounds: [Move] = bodyOnly
                ? [
                    Move(name: "Hunter Push-Ups (tempo 3-1-1)", sets: 5, reps: "12-15", restSeconds: 60, note: "Quest log: chest / triceps"),
                    Move(name: "Pike Push-Ups or HS Hold", sets: 4, reps: "8-12", restSeconds: 75, note: "Shoulder press pattern"),
                    Move(name: "Bulgarian Split Squats", sets: 4, reps: "10/leg", restSeconds: 75, note: "Single-leg power"),
                    Move(name: "Inverted Rows / Table Rows", sets: 4, reps: "10-12", restSeconds: 60, note: "Pull strength"),
                    Move(name: "Hanging Knee Raises", sets: 4, reps: "12-15", restSeconds: 45, note: "Core armor"),
                    Move(name: "Gate Clear Finisher — Burpee Broad Jumps", sets: 3, reps: "8", restSeconds: 90, note: "S-Rank optional push"),
                ]
                : [
                    Move(name: "Barbell or DB Bench Press", sets: 4, reps: "5-8", restSeconds: 120, note: "Main quest — press power"),
                    Move(name: "Weighted Pull-Ups or Lat Pulldown", sets: 4, reps: "6-8", restSeconds: 120, note: "Back rank-up"),
                    Move(name: "Front Squat or Goblet Squat", sets: 4, reps: "6-8", restSeconds: 120, note: "Leg foundation"),
                    Move(name: "DB Romanian Deadlift", sets: 3, reps: "8-10", restSeconds: 90, note: "Posterior chain"),
                    Move(name: "Daily Quest Circuit — Push-Ups", sets: 1, reps: "50 total", restSeconds: 0, note: "System mandatory volume"),
                    Move(name: "Daily Quest — Sit-Ups", sets: 1, reps: "50 total", restSeconds: 0, note: "Core quest"),
                    Move(name: "Shadow Step Run / Row", sets: 1, reps: "10 min hard", restSeconds: 0, note: "Gate sprint conditioning"),
                ]
            return SessionBlueprint(
                title: "Solo Leveling — S-Rank Clear",
                duration: bodyOnly ? 45 : 55,
                intensity: .high,
                workoutType: muscleBias ? .strength : .hiit,
                moves: compounds,
                flavorLine: "Readiness is high. The System opens a high-rank gate — compounds first, then daily quest volume. No wasted reps."
            )

        case .solid:
            let moves: [Move] = bodyOnly
                ? [
                    Move(name: "Push-Up Ladder", sets: 4, reps: "10-12", restSeconds: 45, note: "Steady rank grind"),
                    Move(name: "Bodyweight Squats", sets: 4, reps: "15-20", restSeconds: 45, note: nil),
                    Move(name: "Superman Pulls / YTW", sets: 3, reps: "12", restSeconds: 40, note: "Upper-back armor"),
                    Move(name: "Walking Lunges", sets: 3, reps: "12/leg", restSeconds: 50, note: nil),
                    Move(name: "Plank", sets: 3, reps: "40 sec", restSeconds: 30, note: "Hold the line"),
                    Move(name: "Daily Quest Jog", sets: 1, reps: "12 min easy-mod", restSeconds: 0, note: "Mandatory cardio quest"),
                ]
                : [
                    Move(name: "DB Bench Press", sets: 3, reps: "8-10", restSeconds: 90, note: "Quality over ego"),
                    Move(name: "One-Arm DB Row", sets: 3, reps: "10/side", restSeconds: 75, note: nil),
                    Move(name: "Leg Press or Goblet Squat", sets: 3, reps: "10-12", restSeconds: 90, note: nil),
                    Move(name: "Face Pulls", sets: 3, reps: "15", restSeconds: 45, note: "Shoulder durability"),
                    Move(name: "Daily Quest — Push-Ups", sets: 1, reps: "40 total", restSeconds: 0, note: "System minimum"),
                    Move(name: "Daily Quest — Sit-Ups", sets: 1, reps: "40 total", restSeconds: 0, note: "System minimum"),
                    Move(name: "Easy Run or Bike", sets: 1, reps: "10 min", restSeconds: 0, note: "Zone 2 quest"),
                ]
            return SessionBlueprint(
                title: "Solo Leveling — Daily Quest (B-Rank)",
                duration: 45,
                intensity: .moderate,
                workoutType: .strength,
                moves: moves,
                flavorLine: "Solid hunter day. Clear the daily quest cleanly — volume without sloppy form. Rank climbs on consistency."
            )

        case .moderate:
            let moves: [Move] = [
                Move(name: "Incline Push-Ups or Light Press", sets: 3, reps: "12", restSeconds: 45, note: "Controlled tempo"),
                Move(name: "Band or Cable Row", sets: 3, reps: "12-15", restSeconds: 45, note: nil),
                Move(name: "Box Squat to Parallel (light)", sets: 3, reps: "12", restSeconds: 50, note: "Groove the pattern"),
                Move(name: "Dead Bugs", sets: 3, reps: "10/side", restSeconds: 30, note: "Core control"),
                Move(name: "Reduced Daily Quest — Push-Ups", sets: 1, reps: "25 total", restSeconds: 0, note: "System scaled"),
                Move(name: "Walk or Easy Bike", sets: 1, reps: "12 min", restSeconds: 0, note: "Active clear, not a wipe"),
            ]
            return SessionBlueprint(
                title: "Solo Leveling — Scaled Quest",
                duration: 35,
                intensity: .moderate,
                workoutType: .strength,
                moves: moves,
                flavorLine: "The System scales the quest when the player is not fully recovered. Show up, complete, live to rank up tomorrow."
            )

        case .recover:
            let moves: [Move] = [
                Move(name: "Breathing + Cat-Cow", sets: 2, reps: "8", restSeconds: 20, note: "Nervous system reset"),
                Move(name: "World's Greatest Stretch", sets: 2, reps: "6/side", restSeconds: 20, note: nil),
                Move(name: "Band Pull-Aparts", sets: 3, reps: "15", restSeconds: 30, note: "Blood flow"),
                Move(name: "Glute Bridges", sets: 2, reps: "12", restSeconds: 30, note: nil),
                Move(name: "Easy Shadow Walk", sets: 1, reps: "15-20 min", restSeconds: 0, note: "Mandatory light movement only"),
            ]
            return SessionBlueprint(
                title: "Solo Leveling — Safe Zone Recovery",
                duration: 25,
                intensity: .low,
                workoutType: .mobility,
                moves: moves,
                flavorLine: "Entering a gate under-recovered is how hunters die. Safe zone today — mobility, breath, light walk. Return stronger."
            )
        }
    }

    // MARK: - Demon Slayer

    private static func demonSlayerSession(band: ReadinessBand, equipment: TrainingEquipment) -> SessionBlueprint {
        switch band {
        case .peak, .solid:
            return SessionBlueprint(
                title: band == .peak ? "Total Concentration — Full Forms" : "Breathing Forms — Corps Day",
                duration: band == .peak ? 50 : 42,
                intensity: band == .peak ? .high : .moderate,
                workoutType: .hiit,
                moves: [
                    Move(name: "Diaphragmatic Breathing Ladder", sets: 3, reps: "8 breaths", restSeconds: 20, note: "Total concentration prep"),
                    Move(name: "Jump Rope or High Knees", sets: 4, reps: "45 sec", restSeconds: 30, note: "Footwork cadence"),
                    Move(name: equipment == .bodyweight ? "Push-Up Waves" : "DB Thrusters", sets: 4, reps: "10", restSeconds: 45, note: "Explosive form"),
                    Move(name: "Reverse Lunges + Reach", sets: 3, reps: "10/leg", restSeconds: 40, note: "Hip mobility under load"),
                    Move(name: "Hollow Body Hold", sets: 3, reps: "30 sec", restSeconds: 30, note: "Core steel"),
                    Move(name: "Farmer Carry or Suitcase Carry", sets: 3, reps: "40m", restSeconds: 45, note: "Grip + posture"),
                    Move(name: "Cool-down Flow Stretch", sets: 1, reps: "5 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Breath first. Form second. Power third. Train like the Corps — controlled intensity, never sloppy swings."
            )
        case .moderate, .recover:
            return SessionBlueprint(
                title: "Breath Recovery — Soft Forms",
                duration: 28,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "Box Breathing 4-4-4-4", sets: 4, reps: "1 min", restSeconds: 0, note: "Settle the nervous system"),
                    Move(name: "Hip Openers + Thoracic Rotations", sets: 2, reps: "8/side", restSeconds: 15, note: nil),
                    Move(name: "Slow Bodyweight Squats", sets: 2, reps: "12", restSeconds: 30, note: "Quality only"),
                    Move(name: "Wall Angels", sets: 2, reps: "12", restSeconds: 20, note: nil),
                    Move(name: "Easy Walk", sets: 1, reps: "10 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Even Hashira rest. Breath work and soft forms today — protect the blade for the next fight."
            )
        }
    }

    // MARK: - One Piece

    private static func onePieceSession(band: ReadinessBand, equipment: TrainingEquipment) -> SessionBlueprint {
        switch band {
        case .peak, .solid:
            return SessionBlueprint(
                title: band == .peak ? "Grand Line Strength" : "Crew Training Block",
                duration: 48,
                intensity: band == .peak ? .high : .moderate,
                workoutType: .strength,
                moves: [
                    Move(name: equipment == .bodyweight ? "Plyo Push-Ups" : "Overhead Press", sets: 4, reps: "6-8", restSeconds: 90, note: "Power for the open sea"),
                    Move(name: equipment == .bodyweight ? "Pull-Up Negatives" : "Barbell or Trap-Bar Deadlift", sets: 4, reps: "5-6", restSeconds: 120, note: "Zoro-grade posterior chain"),
                    Move(name: "Walking Lunges", sets: 3, reps: "12/leg", restSeconds: 60, note: nil),
                    Move(name: "Battle Rope or Slam Alternates", sets: 3, reps: "30 sec", restSeconds: 40, note: "Haki intensity finisher"),
                    Move(name: "Hanging Leg Raises", sets: 3, reps: "10", restSeconds: 40, note: nil),
                    Move(name: "Steady Cardio (run/row)", sets: 1, reps: "8 min", restSeconds: 0, note: "Ship-deck conditioning"),
                ],
                flavorLine: "Adventure strength: lift heavy enough to matter, then earn your sea legs with conditioning."
            )
        default:
            return SessionBlueprint(
                title: "Dockside Recovery",
                duration: 25,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "Foam Roll + Hip Flexors", sets: 1, reps: "6 min", restSeconds: 0, note: nil),
                    Move(name: "Light Goblet Squats", sets: 2, reps: "12", restSeconds: 40, note: nil),
                    Move(name: "Band Rows", sets: 2, reps: "15", restSeconds: 30, note: nil),
                    Move(name: "Dock Walk", sets: 1, reps: "12 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Even pirates need a calm port. Light movement, then sleep like you mean it."
            )
        }
    }

    // MARK: - Martial Arts

    private static func martialArtsSession(band: ReadinessBand, equipment: TrainingEquipment) -> SessionBlueprint {
        switch band {
        case .peak, .solid:
            return SessionBlueprint(
                title: band == .peak ? "Fight Camp Intensity" : "Technical Spar Prep",
                duration: 45,
                intensity: band == .peak ? .high : .moderate,
                workoutType: .hiit,
                moves: [
                    Move(name: "Shadowbox or Jump Rope", sets: 4, reps: "2 min", restSeconds: 30, note: "Rounds"),
                    Move(name: "Sprawl + Push-Up", sets: 4, reps: "8", restSeconds: 45, note: nil),
                    Move(name: "Medicine Ball Rotational Throws or Twists", sets: 3, reps: "10/side", restSeconds: 40, note: "Rotational power"),
                    Move(name: "Reverse Lunges", sets: 3, reps: "10/leg", restSeconds: 40, note: nil),
                    Move(name: "Plank Shoulder Taps", sets: 3, reps: "20", restSeconds: 30, note: nil),
                    Move(name: "Neck-friendly Hip Escape Flow (slow)", sets: 2, reps: "6/side", restSeconds: 30, note: "Grappling mobility"),
                ],
                flavorLine: "Train like you fight: rounds, rotation, and hips that can change levels."
            )
        default:
            return SessionBlueprint(
                title: "Mobility & Film Day",
                duration: 25,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "90/90 Hip Switches", sets: 2, reps: "8/side", restSeconds: 15, note: nil),
                    Move(name: "Thoracic Openers", sets: 2, reps: "8/side", restSeconds: 15, note: nil),
                    Move(name: "Light Shadow Movement", sets: 2, reps: "90 sec", restSeconds: 30, note: "Technique only"),
                    Move(name: "Easy Walk", sets: 1, reps: "10 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Champions protect joints. Soft skills and recovery today."
            )
        }
    }

    // MARK: - Military

    private static func militarySession(band: ReadinessBand, equipment: TrainingEquipment) -> SessionBlueprint {
        switch band {
        case .peak, .solid:
            return SessionBlueprint(
                title: band == .peak ? "Green-Light PT" : "Standard Operator Block",
                duration: 40,
                intensity: band == .peak ? .high : .moderate,
                workoutType: .hiit,
                moves: [
                    Move(name: "Push-Ups", sets: 5, reps: "max quality 10-20", restSeconds: 45, note: "Strict form"),
                    Move(name: "Air Squats or Goblet Squats", sets: 4, reps: "15", restSeconds: 45, note: nil),
                    Move(name: "Pull-Ups or Inverted Rows", sets: 4, reps: "AMRAP clean", restSeconds: 60, note: nil),
                    Move(name: "Walking Lunges", sets: 3, reps: "20 steps", restSeconds: 40, note: nil),
                    Move(name: "Plank", sets: 3, reps: "45 sec", restSeconds: 30, note: nil),
                    Move(name: "Ruck Walk or Brisk March", sets: 1, reps: "12-15 min", restSeconds: 0, note: "Optional light pack"),
                ],
                flavorLine: "Standards over vibes. Hit the block clean, log it, stack the days."
            )
        default:
            return SessionBlueprint(
                title: "Admin Recovery",
                duration: 22,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "Joint Circles Flow", sets: 1, reps: "5 min", restSeconds: 0, note: nil),
                    Move(name: "Slow Push-Ups", sets: 2, reps: "8", restSeconds: 40, note: nil),
                    Move(name: "Easy March", sets: 1, reps: "12 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Admin day. Maintain the machine — don't break it."
            )
        }
    }

    // MARK: - Superhero

    private static func superheroSession(band: ReadinessBand, equipment: TrainingEquipment) -> SessionBlueprint {
        switch band {
        case .peak, .solid:
            return SessionBlueprint(
                title: band == .peak ? "Hero Mode Strength" : "Patrol Fitness",
                duration: 48,
                intensity: band == .peak ? .high : .moderate,
                workoutType: .strength,
                moves: [
                    Move(name: equipment == .bodyweight ? "Diamond Push-Ups" : "Bench or Floor Press", sets: 4, reps: "6-8", restSeconds: 100, note: nil),
                    Move(name: "Chin-Ups or Assisted", sets: 4, reps: "6-10", restSeconds: 90, note: nil),
                    Move(name: "Jump Squats or Box Jumps (soft land)", sets: 3, reps: "6", restSeconds: 75, note: "Explosive legs"),
                    Move(name: "Farmer Carries", sets: 3, reps: "40m", restSeconds: 60, note: "Grip of justice"),
                    Move(name: "Hanging Knee Raises", sets: 3, reps: "12", restSeconds: 40, note: nil),
                    Move(name: "Agility Line Hops", sets: 3, reps: "20 sec", restSeconds: 30, note: nil),
                ],
                flavorLine: "Strength, agility, presence. Train like the city needs you tonight."
            )
        default:
            return SessionBlueprint(
                title: "Cave Recovery",
                duration: 24,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "Mobility Circuit", sets: 2, reps: "5 moves × 8", restSeconds: 20, note: nil),
                    Move(name: "Light Band Work", sets: 2, reps: "15", restSeconds: 30, note: nil),
                    Move(name: "Night Walk", sets: 1, reps: "12 min", restSeconds: 0, note: nil),
                ],
                flavorLine: "Even heroes vanish into the cave. Recover so the next call-up counts."
            )
        }
    }

    // MARK: - Athlete

    private static func athleteSession(
        band: ReadinessBand,
        goals: [UserFitnessGoal],
        equipment: TrainingEquipment
    ) -> SessionBlueprint {
        let endurance = goals.contains(.improveEndurance)
        switch band {
        case .peak:
            return SessionBlueprint(
                title: "Performance Power Day",
                duration: 50,
                intensity: .high,
                workoutType: endurance ? .hiit : .strength,
                moves: [
                    Move(name: "A-Skips + Bounds Warm-up", sets: 2, reps: "20m each", restSeconds: 30, note: nil),
                    Move(name: equipment == .bodyweight ? "Pistol Assist Squats" : "Trap-Bar Jump or Box Squat", sets: 4, reps: "5", restSeconds: 120, note: "Power"),
                    Move(name: "Push Press or Pike Push-Ups", sets: 4, reps: "5-6", restSeconds: 100, note: nil),
                    Move(name: "Single-Leg RDL", sets: 3, reps: "8/leg", restSeconds: 75, note: nil),
                    Move(name: endurance ? "Bike Intervals" : "Med Ball Slams", sets: 6, reps: endurance ? "30s on/30s off" : "8", restSeconds: 30, note: nil),
                    Move(name: "Core Anti-Rotation", sets: 3, reps: "10/side", restSeconds: 30, note: nil),
                ],
                flavorLine: "High readiness = quality power. Speed of bar and intent over junk volume."
            )
        case .solid, .moderate:
            return SessionBlueprint(
                title: "Quality Volume Block",
                duration: 42,
                intensity: .moderate,
                workoutType: .strength,
                moves: [
                    Move(name: "Goblet Squat", sets: 3, reps: "10", restSeconds: 75, note: nil),
                    Move(name: "DB Bench or Push-Ups", sets: 3, reps: "10", restSeconds: 75, note: nil),
                    Move(name: "Chest-Supported Row", sets: 3, reps: "12", restSeconds: 60, note: nil),
                    Move(name: "Lateral Bounds", sets: 3, reps: "6/side", restSeconds: 45, note: nil),
                    Move(name: "Dead Bugs", sets: 3, reps: "10/side", restSeconds: 30, note: nil),
                ],
                flavorLine: "Solid day for technical volume. Leave a rep or two in the tank."
            )
        case .recover:
            return classicSession(band: .recover, goals: goals, equipment: equipment)
        }
    }

    // MARK: - Classic

    private static func placeWord(_ equipment: TrainingEquipment) -> String {
        switch equipment {
        case .commercialGym: return "gym"
        case .homeGym: return "home"
        case .industrialGym: return "industrial gym"
        case .bodyweight: return "no-gear"
        case .hotelGym: return "travel"
        case .crossfitBox: return "box"
        case .other: return "gym"
        }
    }

    private static func classicSession(
        band: ReadinessBand,
        goals: [UserFitnessGoal],
        equipment: TrainingEquipment
    ) -> SessionBlueprint {
        let upperBias = goals.contains(.buildMuscle)
        let floor = equipment == .bodyweight || equipment == .hotelGym
        let place = placeWord(equipment)
        switch band {
        case .peak:
            return SessionBlueprint(
                title: upperBias ? "Heavy \(place) press day" : "Full-body \(place)",
                duration: floor ? 45 : 55,
                intensity: .high,
                workoutType: .strength,
                moves: floor
                    ? [
                        Move(name: "Tempo Push-Ups", sets: 4, reps: "8-12", restSeconds: 75, note: "3-1-1 — whatever floor you have"),
                        Move(name: "Pike Push-Ups", sets: 4, reps: "6-10", restSeconds: 75, note: nil),
                        Move(name: "Bulgarian Split Squats", sets: 4, reps: "8/leg", restSeconds: 75, note: "Chair or bed edge"),
                        Move(name: "Table / Towel Rows", sets: 4, reps: "8-12", restSeconds: 60, note: nil),
                        Move(name: "Hip Bridges", sets: 3, reps: "12", restSeconds: 45, note: nil),
                        Move(name: "Dead Bug", sets: 3, reps: "8/side", restSeconds: 30, note: nil),
                    ]
                    : upperBias
                    ? [
                        Move(name: "Barbell or DB Bench Press", sets: 4, reps: "6-8", restSeconds: 120, note: nil),
                        Move(name: "Weighted Pull-Ups or Lat Pulldown", sets: 4, reps: "6-8", restSeconds: 120, note: nil),
                        Move(name: "Overhead Press", sets: 3, reps: "8-10", restSeconds: 90, note: nil),
                        Move(name: "Barbell or DB Rows", sets: 3, reps: "8-10", restSeconds: 90, note: nil),
                        Move(name: "Incline DB Press", sets: 3, reps: "10-12", restSeconds: 75, note: nil),
                        Move(name: "Face Pulls", sets: 3, reps: "15-20", restSeconds: 45, note: nil),
                    ]
                    : [
                        Move(name: "Back Squat or Goblet Squat", sets: 4, reps: "6-8", restSeconds: 120, note: nil),
                        Move(name: "Bench Press", sets: 4, reps: "6-8", restSeconds: 120, note: nil),
                        Move(name: "Romanian Deadlift", sets: 3, reps: "8", restSeconds: 100, note: nil),
                        Move(name: "Pull-Ups or Lat Pulldown", sets: 3, reps: "8-10", restSeconds: 90, note: nil),
                        Move(name: "Walking Lunges", sets: 2, reps: "10/leg", restSeconds: 60, note: nil),
                    ],
                flavorLine: "Body is ready. Use the gear you actually have today."
            )
        case .solid:
            return SessionBlueprint(
                title: "Steady \(place) volume",
                duration: 50,
                intensity: .moderate,
                workoutType: .strength,
                moves: floor
                    ? [
                        Move(name: "Push-Up Ladder", sets: 3, reps: "8-12", restSeconds: 45, note: nil),
                        Move(name: "Split Squats", sets: 3, reps: "10/leg", restSeconds: 50, note: nil),
                        Move(name: "Backpack Rows", sets: 3, reps: "12", restSeconds: 45, note: "Suitcase or backpack"),
                        Move(name: "Hip Hinges", sets: 3, reps: "12", restSeconds: 45, note: nil),
                        Move(name: "Side Plank", sets: 2, reps: "30 sec/side", restSeconds: 30, note: nil),
                    ]
                    : [
                        Move(name: "DB or Machine Press", sets: 3, reps: "8-10", restSeconds: 90, note: nil),
                        Move(name: "Lat Pulldown or Row", sets: 3, reps: "10-12", restSeconds: 75, note: nil),
                        Move(name: "Goblet Squat", sets: 3, reps: "10-12", restSeconds: 75, note: nil),
                        Move(name: "Face Pulls or Band Pulls", sets: 3, reps: "15", restSeconds: 45, note: nil),
                        Move(name: "Lateral Raises", sets: 3, reps: "12-15", restSeconds: 45, note: nil),
                    ],
                flavorLine: "Good enough to train — not a PR hunt. Quality volume where you are."
            )
        case .moderate:
            return SessionBlueprint(
                title: "Controlled \(place)",
                duration: 40,
                intensity: .moderate,
                workoutType: .strength,
                moves: [
                    Move(name: floor ? "Sit-to-Stand Squats" : "Goblet Squats", sets: 3, reps: "12", restSeconds: 60, note: nil),
                    Move(name: "Push-Ups (elevate if needed)", sets: 3, reps: "10-12", restSeconds: 45, note: nil),
                    Move(name: floor ? "Table Rows" : "DB Rows", sets: 3, reps: "12", restSeconds: 45, note: nil),
                    Move(name: "Hip Hinges (light)", sets: 3, reps: "12", restSeconds: 60, note: nil),
                    Move(name: "Plank", sets: 2, reps: "40 sec", restSeconds: 30, note: nil),
                ],
                flavorLine: "Keep the signal high and the stress honest. Movement quality wins today."
            )
        case .recover:
            return SessionBlueprint(
                title: "Recovery where you are",
                duration: 30,
                intensity: .low,
                workoutType: .mobility,
                moves: [
                    Move(name: "Breathing + Cat-Cow", sets: 2, reps: "8", restSeconds: 20, note: nil),
                    Move(name: "World's Greatest Stretch", sets: 2, reps: "8 each side", restSeconds: 20, note: nil),
                    Move(name: floor ? "Towel Pull-Aparts" : "Band Pull-Aparts", sets: 3, reps: "15", restSeconds: 30, note: nil),
                    Move(name: "Hip Bridges", sets: 2, reps: "10", restSeconds: 40, note: nil),
                    Move(name: "Easy Walk", sets: 1, reps: "12 min", restSeconds: 0, note: "Outside if you can"),
                ],
                flavorLine: "Recovery is training. Light movement, blood flow, no ego."
            )
        }
    }

    // MARK: - Narrative (combinatorial voice)

    private static func buildNarrative(
        theme: AriaTrainingTheme,
        context: TrainerContext,
        session: SessionBlueprint,
        band: ReadinessBand,
        guidanceOnly: Bool,
        input: String
    ) -> String {
        let detected = AriaThemeResolver.detect(in: input)
        var flavor = session.flavorLine

        // Theme-band appendages stay structural; voice engine revoices delivery.
        if theme == .soloLeveling {
            switch band {
            case .peak:
                flavor += " Daily quest upgraded: compounds as main gate clears; bodyweight volume is System minimum."
            case .solid:
                flavor += " Clear the daily quest cleanly — ranks move on logged volume."
            case .moderate:
                flavor += " Scaled quest — completion over heroics."
            case .recover:
                flavor += " Safe zone. Sleep, protein, and a walk are the XP."
            }
        }

        let facts = AriaSpeechFacts(
            sessionTitle: session.title,
            sessionDuration: session.duration,
            sessionIntensity: session.intensity.label.lowercased() + " intensity",
            sessionFlavor: flavor,
            themeJustLocked: detected != nil && detected != .classic,
            themeLabel: theme.label
        )

        var speech = AriaVoiceEngine.speak(
            intent: .trainingPlan,
            context: context,
            input: input,
            facts: facts,
            themeOverride: theme
        )

        // Cycle phase stays in Cycle Health — not in workout chat.
        // (Training bias already applied via band stepDown; prescription lives
        // in MenstrualHealthView.)
        // Drug names and doses stay out of the plan the person hears.
        // The lifestyle note only says the session was built around what
        // they already take, and that it is not a prescription.
        var spoken = ForgeConditionSafety.sanitize(speech)
        let medicationNote = context.medicationLayer.planNote
        if !medicationNote.isEmpty {
            spoken += " " + medicationNote
        }
        if AriaCoachSpeechGuard.containsBanned(spoken) {
            spoken = spoken.replacingOccurrences(of: "Recovery", with: "Rest")
            spoken = spoken.replacingOccurrences(of: "recovery", with: "rest")
        }
        return spoken
    }

    private static func suggestedActions(
        theme: AriaTrainingTheme,
        band: ReadinessBand,
        guidanceOnly: Bool
    ) -> [String] {
        var actions: [String] = ["Start this session", "Swap for easier day"]
        if theme == .soloLeveling {
            actions.append("Explain daily quest rules")
            if band == .peak { actions.append("Add S-Rank finisher") }
        } else if theme != .classic {
            actions.append("Switch to classic plan")
        } else {
            actions.append("Try Solo Leveling style")
        }
        if band == .recover || guidanceOnly {
            actions.append("Recovery checklist")
        } else {
            actions.append("Plan the rest of my week")
        }
        return actions
    }
}

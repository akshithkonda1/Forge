import XCTest
@testable import ForgeSwift

final class CycleVaultAppTests: XCTestCase {

    func testReportUploadBodyIsAHashContract() throws {
        let cipher = Data("sealed-box".utf8)
        let body = CycleReportUploadClient.uploadJSON(ciphertext: cipher)
        XCTAssertEqual(
            Set(body.keys),
            Set(["contentType", "encrypted", "cipher", "keyBits", "boxVersion", "byteLength", "contentMd5"])
        )
        XCTAssertEqual(body["contentType"] as? String, "application/octet-stream")
        XCTAssertEqual(body["encrypted"] as? Bool, true)
        XCTAssertEqual(body["cipher"] as? String, "AES-256-GCM")
        XCTAssertEqual(body["keyBits"] as? Int, 256)
        XCTAssertEqual(body["boxVersion"] as? Int, 1)
        XCTAssertEqual(body["byteLength"] as? Int, cipher.count)
        let digest = body["contentMd5"] as? String
        XCTAssertNotNil(digest)
        XCTAssertFalse(digest?.contains("sealed-box") == true)
        let encoded = String(data: try JSONSerialization.data(withJSONObject: body), encoding: .utf8) ?? ""
        for leaked in ["windowMonths", "plaintext", "keyHex", "symptoms", "period"] {
            XCTAssertFalse(encoded.contains(leaked), leaked)
        }
    }

    func testSelectableSupportRolesArePartnerRelativeParent() {
        XCTAssertEqual(CycleSupportRole.selectableRoles, [.romantic, .family, .child])
        XCTAssertEqual(CycleSupportRole.romantic.label, "Partner")
        XCTAssertEqual(CycleSupportRole.family.label, "Relative")
        XCTAssertEqual(CycleSupportRole.child.label, "Parent")
    }

    func testMonthlyDigestNeverCopiesNotesOrFertileFields() throws {
        let logs = [
            CycleDayLog(dayKey: "2026-09-01", flow: .medium, symptoms: [.cramps], notes: "private diary", painScale: 4),
            CycleDayLog(dayKey: "2026-09-02", flow: .light, symptoms: [.fatigue], notes: "do not leak"),
            CycleDayLog(dayKey: "2026-09-10", flow: .none, mucus: .eggWhite, notes: "fertile-ish"),
        ]
        var snap = MenstrualCycleSnapshot.empty
        snap.cycleLengthMedian = 28
        snap.periodLengthMedian = 5
        snap.accuracyMAE = 1.2
        snap.accuracySampleCount = 4
        let digest = CycleMonthlyDigestFactory.make(
            monthKey: "2026-09",
            logs: logs,
            snapshot: snap,
            settings: .default
        )
        let data = try JSONEncoder().encode(digest)
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("private diary"))
        XCTAssertFalse(json.contains("do not leak"))
        XCTAssertFalse(json.lowercased().contains("fertile"))
        XCTAssertFalse(json.lowercased().contains("eggwhite") || json.lowercased().contains("egg_white"))
        XCTAssertEqual(digest.daysLogged, 3)
        XCTAssertEqual(digest.bleedingDays, 2)
        XCTAssertEqual(digest.symptomCounts["Cramps"], 1)
    }

    func testSettingsDecodePeriodTrainingStyleDefault() throws {
        let json = """
        {"enabled":true,"shareWithAria":false,"typicalLutealDays":14,"usesHormonalContraception":false,"notes":"","privacyAcknowledged":true,"calibrationOffsetDays":0,"highAccuracyMode":true,"overdueWidenDays":0}
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(MenstrualTrackingSettings.self, from: json)
        XCTAssertEqual(settings.lifestyleGoal, .none)
        XCTAssertEqual(settings.periodTrainingStyle, .easy)
        XCTAssertEqual(settings.discretionMode, .kind)
        XCTAssertTrue(settings.highAccuracyMode)
    }

    func testExtraCareMarksDigestThoughtfulnessWithoutPhaseChange() {
        var snap = MenstrualCycleSnapshot.empty
        snap.trackingEnabled = true
        snap.phase = .follicular
        snap.extraCareRequested = true
        let digest = PartnerCycleDigest(redacting: snap, tier: .supportCoach)
        XCTAssertTrue(digest.extraThoughtfulnessHelps)
        XCTAssertEqual(digest.phase, .rebuilding)
        XCTAssertNil(digest.periodDay)
    }

    func testAvoidPregnancyJSONDecodesAsIntimacy() throws {
        let data = Data("\"avoidPregnancy\"".utf8)
        let goal = try JSONDecoder().decode(CycleGoal.self, from: data)
        XCTAssertEqual(goal, .intimacy)
        XCTAssertEqual(goal.label, "Intimacy & sex")
    }

    func testDigestWindowKeepsTrailingMonthsFromLogs() {
        let logs = [
            CycleDayLog(dayKey: "2026-01-10", flow: .medium),
            CycleDayLog(dayKey: "2026-02-10", flow: .light),
            CycleDayLog(dayKey: "2026-03-10", flow: .medium),
            CycleDayLog(dayKey: "2026-04-10", flow: .light),
            CycleDayLog(dayKey: "2026-05-10", flow: .medium),
        ]
        let months = CycleMonthlyDigestFactory.window(
            months: 3,
            logs: logs,
            snapshot: .empty,
            settings: .default
        )
        XCTAssertEqual(months.map(\.monthKey), ["2026-03", "2026-04", "2026-05"])
    }

    func testIntimacyCurriculumIsNotAContraceptive() {
        let blob = [
            SexualHealthCurriculum.safeSexBasics(),
            SexualHealthCurriculum.positionsAndIdeas(for: .menstruation),
            SexualHealthCurriculum.thingsYouCanTry(for: .luteal),
            SexualHealthCurriculum.partnerAndYouTips(roleHint: nil),
            SexualHealthCurriculum.periodSex(phase: .menstruation),
            SexualHealthCurriculum.periodSexEvaluation(
                phase: .menstruation,
                isBleeding: true,
                flow: .medium,
                painScale: 3,
                symptoms: [.cramps],
                dayInCycle: 2
            ).asAriaSpeech,
            SexualHealthCurriculum.medicalDisclaimer,
        ].joined(separator: "\n").lowercased()
        XCTAssertTrue(blob.contains("consent"))
        XCTAssertTrue(blob.contains("positions") || blob.contains("side-lying") || blob.contains("spooning"))
        XCTAssertTrue(blob.contains("friend") && blob.contains("help"))
        XCTAssertTrue(blob.contains("not a birth-control") || blob.contains("not an fda"))
        XCTAssertTrue(blob.contains("you still decide") || blob.contains("still decide"))
        XCTAssertFalse(blob.contains("pearl index"))
        XCTAssertFalse(blob.contains("forge is a contraceptive"))
    }

    func testAriaCycleToolsRoutesPositionsAndDoesNotTreatExerciseAsSex() {
        XCTAssertFalse(AriaCoachAgentRouter.isCycleQuery("what should I exercise today"))
        XCTAssertTrue(AriaCoachAgentRouter.isCycleQuery("what positions can we try"))
        XCTAssertTrue(AriaCoachAgentRouter.isCycleQuery("tips for my partner during sex"))
        let composed = AriaCycleTools.compose(
            text: "positions and things we can try",
            phase: .menstruation,
            relationshipLabel: nil,
            reportText: nil,
            trainingText: nil
        )
        XCTAssertNotNil(composed)
        XCTAssertTrue(composed?.lowercased().contains("lube") == true)
        XCTAssertTrue(composed?.contains("Forge") == true)
        XCTAssertTrue(composed?.contains("on this iPhone") == true
                      || composed?.contains("On this iPhone") == true)
    }

    func testRemoteInferenceStripsHealthLedger() {
        var payload = ARIAContextPayload(
            timestamp: "2026-09-05T00:00:00Z",
            sleep: .init(hrv: 62),
            readiness: .init(recoveryScore: 71),
            training: .init(),
            activity: .init(steps3DayAvg: 8000),
            chronotype: .init(),
            body: .init(weightKg: 70),
            nutrition: .init(),
            profile: .init(constraints: ["cycle luteal volume cap"]),
            progress: .init(workoutsCompleted30d: 12),
            lifestyle: .init(
                tags: [
                    "cycle_phase:luteal",
                    "persona:stressed",
                    "life_ops:load:heavy",
                    "life_ops:interview:1",
                    "life_ops:travel:d60",
                    "reminders:overdue:2",
                ],
                recentPatterns: [
                    "cycle:bleeding",
                    "life_ops_brief: The board is heavy — overdue reminders or a packed calendar.",
                    "life_context_brief: a shared conversation fact",
                ],
                goals: ["run"],
                cyclePhaseDirective: "secret phase law"
            ),
            clinicalData: .init(
                allergies: ["peanuts"],
                medications: [],
                conditions: [],
                immunizations: [],
                labResults: [],
                procedures: []
            ),
            medicationLayer: MedicationContextLayer(
                onFile: [
                    MedicationContextEntry(
                        id: "health:lipitor",
                        name: "Lipitor",
                        generic: "atorvastatin",
                        brand: "Lipitor",
                        archetype: "Cardiovascular",
                        disease: "High cholesterol",
                        source: "health"
                    )
                ],
                mentioned: [
                    MedicationContextEntry(
                        id: "mentioned:xcopri",
                        name: "Xcopri",
                        generic: "cenobamate",
                        brand: "Xcopri",
                        archetype: "Neurology",
                        disease: "Epilepsy",
                        source: "mentioned"
                    )
                ],
                archetypes: ["Cardiovascular", "Neurology"],
                diseases: ["Epilepsy", "High cholesterol"]
            )
        )
        payload = AriaOnDeviceHealthPolicy.strippedForRemoteInference(payload)
        XCTAssertNil(payload.sleep.hrv)
        XCTAssertNil(payload.readiness.recoveryScore)
        XCTAssertNil(payload.body.weightKg)
        XCTAssertNil(payload.progress.workoutsCompleted30d)
        XCTAssertNil(payload.lifestyle.cyclePhaseDirective)
        XCTAssertNil(payload.clinicalData)
        XCTAssertEqual(payload.medicationLayer?.onFile.count, 0)
        XCTAssertEqual(payload.medicationLayer?.mentioned.first?.generic, "cenobamate")
        XCTAssertFalse(payload.lifestyle.tags.contains { $0.hasPrefix("cycle") })
        XCTAssertFalse(payload.lifestyle.tags.contains { $0.hasPrefix("life_ops") })
        XCTAssertFalse(payload.lifestyle.tags.contains { $0.hasPrefix("reminders:") })
        XCTAssertFalse(payload.lifestyle.recentPatterns.contains { $0.lowercased().hasPrefix("life_ops") })
        XCTAssertFalse(payload.lifestyle.recentPatterns.contains { $0.lowercased().hasPrefix("life_context") })
        XCTAssertFalse(payload.lifestyle.recentPatterns.contains { $0.hasPrefix("cycle:") })
        XCTAssertTrue(payload.lifestyle.tags.contains("persona:stressed"))
        XCTAssertTrue(payload.profile.constraints.isEmpty)
    }

    func testRemoteChatRequestSendsConversationTotalTurns() throws {
        var payload = ARIAContextPayload(
            timestamp: "2026-09-29T00:00:00Z",
            sleep: .init(),
            readiness: .init(),
            training: .init(),
            activity: .init(),
            chronotype: .init(),
            body: .init(),
            nutrition: .init(),
            profile: .init(),
            progress: .init(),
            lifestyle: .init()
        )
        payload.conversation = .init(
            recentTurns: [.init(role: "user", content: "hi")],
            summary: nil,
            totalTurns: 11
        )
        payload = AriaOnDeviceHealthPolicy.strippedForRemoteInference(payload)
        XCTAssertEqual(payload.conversation?.totalTurns, 11)

        payload.conversation = .init(
            recentTurns: [.init(role: "user", content: "what should I train")],
            summary: """
            Standing insights: Cycle: Pregnancy tracking pauses period and ovulation estimates. Forge is not prenatal care. \
            | Cycle: Postpartum tracking keeps bleeding you log. \
            | Cycle: Menopause tracking keeps symptoms and turns cycle-date predictions off.
            """,
            totalTurns: 11
        )
        payload = AriaOnDeviceHealthPolicy.strippedForRemoteInference(payload)
        let summary = payload.conversation?.summary ?? ""
        XCTAssertFalse(summary.localizedCaseInsensitiveContains("pregnancy"))
        XCTAssertFalse(summary.localizedCaseInsensitiveContains("postpartum"))
        XCTAssertFalse(summary.localizedCaseInsensitiveContains("menopause"))
        XCTAssertFalse(summary.localizedCaseInsensitiveContains("prenatal"))
        XCTAssertEqual(payload.conversation?.recentTurns.first?.content, "what should I train")
        XCTAssertEqual(payload.conversation?.totalTurns, 11)

        let request = AriaChatRequest(
            userId: "user-1",
            message: "hi",
            context: payload,
            recentMetrics: nil,
            permissions: nil,
            voiceMode: false
        )
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let context = try XCTUnwrap(json["context"] as? [String: Any])
        let conversation = try XCTUnwrap(context["conversation"] as? [String: Any])
        XCTAssertEqual(conversation["totalTurns"] as? Int, 11)
    }
}

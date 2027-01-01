import Foundation
import ForgeCore

/// How ARIA is allowed to touch health data.
///
/// Wearables write to Apple Health. Forge reads that ledger on this device.
/// Health data always stays on device, never goes to a server.
///
/// Off-device is only:
/// - Claude / Grok for language (the user message, never the HealthKit ledger)
/// - the user account database (email for Cognito)
/// - TTS of what ARIA already decided to say
enum AriaOnDeviceHealthPolicy {

    static let wearableLedgerLine = ForgePrivacyCopy.healthStaysOnDevice

    static let remoteInferenceLine = ForgePrivacyCopy.healthStaysOnDevice

    /// Prefix of the Life Context brief in `lifestyle.recentPatterns`.
    static let lifeContextBriefPrefix = "life_context_brief: "
    static let lifeOpsBriefPrefix = "life_ops_brief: "

    /// Reminders counts, shared-conversation facts, and the Life Ops digest
    /// (calendar + reminder load). Built fresh for this payload and never
    /// written into `context`, so none of it is persisted. On-device ARIA
    /// reads it; AriaOnDeviceHealthPolicy strips it before /ai/chat.
    static func isOnDeviceOnlyLifeContext(_ value: String) -> Bool {
        let v = value.lowercased()
        return v.hasPrefix("reminders:")
            || v.hasPrefix("life_context")
            || v.hasPrefix("life_ops")
            || v.hasPrefix("scout_gap:")
    }

    /// Drops pregnancy, postpartum, and menopause tracking lines before a cloud request.
    /// The owner's own words that do not carry that tracking copy are left in place.
    static func withoutLifeStageStatus(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").compactMap { line -> String? in
            let kept = line.components(separatedBy: " | ").filter { !isLifeStageStatus($0) }
            let joined = kept.joined(separator: " | ")
            return joined.isEmpty ? nil : joined
        }
        return lines.joined(separator: "\n")
    }

    static func isLifeStageStatus(_ text: String) -> Bool {
        let value = text.lowercased()
        if value.contains("pregnancy tracking") || value.contains("postpartum tracking")
            || value.contains("menopause tracking") {
            return true
        }
        if value.contains("tracking a pregnancy") || value.contains("tracking postpartum")
            || value.contains("tracking menopause") {
            return true
        }
        if value.contains("not prenatal") {
            return true
        }
        if value.contains("no period expected") || value.contains("not to expect a period") {
            return true
        }
        if value.contains("cycle:") && (value.contains("pregnan") || value.contains("postpartum") || value.contains("menopause") || value.contains("no period expected")) {
            return true
        }
        return false
    }

    static func isHealthLedgerTag(_ tag: String) -> Bool {
        let t = tag.lowercased()
        if t.hasPrefix("cycle:") || t.hasPrefix("cycle_phase:") || t.hasPrefix("cycle_day:")
            || t.hasPrefix("cycle_privacy:") || t.hasPrefix("partner_cycle:")
            || t.hasPrefix("partner_phase:") || t.hasPrefix("partner_day:")
            || t.hasPrefix("partner_name:") || t.hasPrefix("support_cycle:")
            || t.hasPrefix("scout_gap:")
            || t.hasPrefix("qol:") || t.hasPrefix("steps:") || t.hasPrefix("protein:")
            || t.hasPrefix("hydration:") || t.hasPrefix("recovery:") || t.hasPrefix("sleep")
            || t.hasPrefix("hrv") || t.hasPrefix("ingest:") {
            return true
        }
        return false
    }

    /// Context Claude/Grok are allowed to see: coaching prefs and conversation,
    /// not sleep/HRV/cycle/clinical samples from Apple Health, and not names.
    static func strippedForRemoteInference(_ payload: ARIAContextPayload) -> ARIAContextPayload {
        var out = payload
        out.sleep = ARIAContextPayload.SleepDomain()
        out.readiness = ARIAContextPayload.ReadinessDomain()
        out.training = ARIAContextPayload.TrainingDomain()
        out.activity = ARIAContextPayload.ActivityDomain()
        out.chronotype = ARIAContextPayload.ChronotypeDomain()
        out.body = ARIAContextPayload.BodyDomain()
        out.nutrition = ARIAContextPayload.NutritionDomain()
        out.progress = ARIAContextPayload.ProgressDomain()
        out.aging = nil
        out.clinicalData = nil
        if var layer = out.medicationLayer {
            layer.onFile = []
            layer.archetypes = Array(Set(layer.mentioned.map(\.archetype))).sorted()
            layer.diseases = Array(Set(layer.mentioned.map(\.disease))).sorted()
            out.medicationLayer = layer.isEmpty ? nil : layer
        }
        out.lifestyle.cyclePhaseDirective = nil
        if var conversation = out.conversation {
            if let summary = conversation.summary {
                let stripped = Self.withoutLifeStageStatus(summary)
                conversation.summary = stripped.isEmpty ? nil : stripped
            }
            conversation.recentTurns = conversation.recentTurns.map { turn in
                ARIAContextPayload.ConversationDomain.Turn(
                    role: turn.role,
                    content: withoutLifeStageStatus(turn.content)
                )
            }
            out.conversation = conversation
        }
        out.lifestyle.tags = out.lifestyle.tags
            .filter { !isHealthLedgerTag($0) && !$0.hasPrefix("med_onfile:") && !isOnDeviceOnlyLifeContext($0) }
            .map { tag in
                tag.hasPrefix("calendar:") ? (FakeCalendarPack.isAllowedIngestTag(tag) ? tag : nil) : tag
            }
            .compactMap { $0 }
        out.lifestyle.recentPatterns = out.lifestyle.recentPatterns.filter { pattern in
            let p = pattern.lowercased()
            return !p.hasPrefix("cycle:") && !p.contains("cycle_phase") && !isOnDeviceOnlyLifeContext(pattern)
                && !p.hasPrefix("scout_gap:")
        }
        out.profile.constraints = out.profile.constraints.filter { line in
            let l = line.lowercased()
            return !l.contains("menstru") && !l.contains("luteal") && !l.contains("follicular")
                && !l.contains("ovulat") && !l.hasPrefix("cycle")
                && !l.hasPrefix("med:health:") && !l.hasPrefix("med:saved:")
                && !l.contains("scout_gap")
                && !ForgeConditionSafety.containsBannedSpeech(line)
        }
        let patternFacts = AriaPersonalPatternEngine.remoteFacts(
            AriaPersonalPatternEngine.Store.load()
        )
        out.lifestyle.recentPatterns = patternFacts
        let sleepHours = payload.sleep.durationMinutes.map { $0 / 60.0 }
        let readiness = payload.readiness.recoveryScore.map { ($0).forgeRoundedInt }
        let safetyChanged = payload.profile.constraints.contains {
            $0.lowercased().contains("safety rule")
        }
        let facts = AriaDeviceEgress.computedFacts(
            sleepHours: sleepHours,
            readiness: readiness,
            gymLabel: "",
            patternFlags: patternFacts,
            safetyChanged: safetyChanged
        )
        out.lifestyle.tags.append(contentsOf: facts.keys.map { key in
            switch key {
            case "sleep_band": return "sleep_band:\(facts.sleepBand)"
            case "readiness_band": return "readiness_band:\(facts.readinessBand)"
            case "safety_changed": return "safety_changed:true"
            default: return "fact:\(key)"
            }
        })
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            var log = AriaDeviceEgress.load()
            log = AriaDeviceEgress.record(
                log,
                kind: .chatFacts,
                summary: facts.summary,
                factKeys: facts.keys + patternFacts
            )
            AriaDeviceEgress.save(log)
        }
        return out
    }
}

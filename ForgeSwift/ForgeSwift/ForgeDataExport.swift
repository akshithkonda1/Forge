import Foundation
import ForgeCore

/// The JSON file behind "Export my data". It is a snapshot of what Forge
/// already keeps on this iPhone. Sharing it is the person's choice. Forge
/// does not upload it. The persistence id stays out of the file, so the
/// Account row and the JSON agree. Chat, medicine, cycle notes, and people
/// stay out too.
enum ForgeDataExport {
    static let format = "forge-data"

    static let shareLine = "This file leaves this iPhone only when you share it."
    static let promise = ForgePrivacyCopy.healthStaysOnDevice
    static let quietTitle = "Nothing logged yet"
    static let quietMessage = "The file is still yours. It is just quiet."
    static let preparingTitle = "Preparing your file"
    static let errorTitle = "Couldn't write the file"
    static let errorMessage = "Try again in a moment."

    /// Named so the screen and the file agree. None of these are written into the JSON.
    static let leftOnPhone = [
        "Apple Health samples",
        "Chats with ARIA",
        "Medicine",
        "Cycle notes",
        "People you added",
    ]

    struct WorkoutLine: Equatable, Sendable {
        var id: String
        var date: String
        var name: String
        var duration: Int
    }

    struct RecordLine: Equatable, Sendable {
        var exercise: String
        var value: Double
        var unit: String
        var date: String
    }

    struct Snapshot: Equatable, Sendable {
        var exportedAt: Date
        var profileName: String
        var readinessOverall: Int
        var steps: Int
        var activeCalories: Int
        var hrv: Int
        var restingHR: Int
        var totalSleepMinutes: Int
        var sources: [String]
        var workouts: [WorkoutLine]
        var personalRecords: [RecordLine]
    }

    struct Row: Equatable, Sendable, Identifiable {
        var label: String
        var value: String
        var unit: String? = nil
        var detail: String? = nil
        var id: String { label }
    }

    struct Document: Equatable, Sendable {
        var fileName: String
        var json: String
        var rows: [Row]
        var isQuiet: Bool
    }

    enum Failure: Error, Equatable {
        case unreadableJSON
        case couldNotWrite
    }

    /// Day, then time of day, then a short token. Two exports on the same
    /// calendar day do not share a name, including two in the same second.
    static func fileName(
        exportedAt: Date,
        calendar: Calendar = .current,
        token: String = UUID().uuidString
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = formatter.string(from: exportedAt)
        return "Forge-data-\(stamp)-\(tokenSuffix(token)).json"
    }

    private static func tokenSuffix(_ token: String) -> String {
        var suffix = ""
        for scalar in token.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            suffix.unicodeScalars.append(scalar)
            if suffix.count == 8 { break }
        }
        return suffix.isEmpty ? "export" : suffix
    }

    static func isQuiet(_ snapshot: Snapshot) -> Bool {
        let named = !snapshot.profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let scored = snapshot.readinessOverall > 0
        let measuredToday = snapshot.steps > 0
            || snapshot.activeCalories > 0
            || snapshot.hrv > 0
            || snapshot.restingHR > 0
            || snapshot.totalSleepMinutes > 0
        return !named
            && !scored
            && !measuredToday
            && snapshot.workouts.isEmpty
            && snapshot.personalRecords.isEmpty
            && snapshot.sources.isEmpty
    }

    static func rows(for snapshot: Snapshot) -> [Row] {
        let name = snapshot.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sources = sourceSummary(snapshot.sources)
        return [
            Row(label: "Account", value: "On this iPhone"),
            Row(label: "Name", value: name.isEmpty ? "Not set" : name),
            Row(label: "Readiness", value: snapshot.readinessOverall > 0 ? "\(snapshot.readinessOverall)" : "—"),
            Row(label: "Steps", value: measured(snapshot.steps), unit: snapshot.steps > 0 ? "steps" : nil),
            Row(label: "Sleep", value: sleepText(snapshot.totalSleepMinutes)),
            Row(label: "Active energy", value: measured(snapshot.activeCalories), unit: snapshot.activeCalories > 0 ? "kcal" : nil),
            Row(label: "HRV", value: measured(snapshot.hrv), unit: snapshot.hrv > 0 ? "ms" : nil),
            Row(label: "Resting heart rate", value: measured(snapshot.restingHR), unit: snapshot.restingHR > 0 ? "bpm" : nil),
            Row(label: "Sessions", value: "\(snapshot.workouts.count)"),
            Row(label: "Records", value: "\(snapshot.personalRecords.count)"),
            Row(label: "Sources", value: sources.value, detail: sources.detail),
        ]
    }

    static func document(
        from snapshot: Snapshot,
        calendar: Calendar = .current,
        token: String = UUID().uuidString
    ) -> Result<Document, Failure> {
        let payload = jsonObject(snapshot)
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return .failure(.unreadableJSON)
        }
        return .success(Document(
            fileName: fileName(exportedAt: snapshot.exportedAt, calendar: calendar, token: token),
            json: json,
            rows: rows(for: snapshot),
            isQuiet: isQuiet(snapshot)
        ))
    }

    static func write(_ document: Document, to directory: URL) -> Result<URL, Failure> {
        let url = directory.appendingPathComponent(document.fileName)
        do {
            try Data(document.json.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            return .success(url)
        } catch {
            return .failure(.couldNotWrite)
        }
    }

    // MARK: - JSON

    static func jsonObject(_ snapshot: Snapshot) -> [String: Any] {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime]
        return [
            "format": format,
            "exportedAt": stamp.string(from: snapshot.exportedAt),
            "profileName": snapshot.profileName,
            "readiness": snapshot.readinessOverall,
            "dailyMetrics": [
                "steps": snapshot.steps,
                "activeCalories": snapshot.activeCalories,
                "hrv": snapshot.hrv,
                "restingHR": snapshot.restingHR,
                "totalSleepMinutes": snapshot.totalSleepMinutes,
            ],
            "sources": snapshot.sources,
            "workouts": snapshot.workouts.map {
                ["id": $0.id, "date": $0.date, "name": $0.name, "duration": $0.duration]
            },
            "personalRecords": snapshot.personalRecords.map {
                ["exercise": $0.exercise, "value": $0.value, "unit": $0.unit, "date": $0.date]
            },
        ]
    }

    // MARK: - Display

    static func measured(_ value: Int) -> String {
        value > 0 ? grouped(value) : "—"
    }

    static func sleepText(_ minutes: Int) -> String {
        guard minutes > 0 else { return "—" }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 && rest > 0 { return "\(hours)h \(rest)m" }
        if hours > 0 { return "\(hours)h" }
        return "\(rest)m"
    }

    static func sourceSummary(_ sources: [String]) -> (value: String, detail: String?) {
        let names = sources.map { CloudSourceLabel.displayName(for: $0) }.filter { !$0.isEmpty }
        guard !names.isEmpty else { return ("None yet", nil) }
        return ("\(names.count)", names.joined(separator: ", "))
    }

    private static func grouped(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

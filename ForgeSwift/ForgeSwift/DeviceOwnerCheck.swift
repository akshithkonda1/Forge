import LocalAuthentication

/// Face ID, with the phone's passcode as the fallback.
enum DeviceOwnerCheck {
    enum Outcome: Equatable {
        case confirmed
        case declined
        /// The phone has no passcode, so there is nothing to ask. The file's
        /// own passphrase still protects it.
        case notSetUp
    }

    static func shouldProceed(_ outcome: Outcome) -> Bool {
        outcome != .declined
    }

    static func confirm(reason: String) async -> Outcome {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .notSetUp
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return ok ? .confirmed : .declined
        } catch {
            return .declined
        }
    }
}

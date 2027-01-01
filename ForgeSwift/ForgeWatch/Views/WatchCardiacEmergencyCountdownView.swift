import SwiftUI
import ForgeCore

struct WatchCardiacEmergencyCountdownView: View {
    let emergency: AriaCardiacEmergency
    let remainingSeconds: Int

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(emergency.title)
                    .font(ForgeType.Compact.headline)
                    .multilineTextAlignment(.center)
                Text("\(remainingSeconds)")
                    .font(ForgeType.Compact.metric)
                    .monospacedDigit()
                    .accessibilityLabel("\(remainingSeconds) seconds remaining")
                Text(vitalSummary)
                    .font(ForgeType.Compact.caption)
                    .multilineTextAlignment(.center)
                Text(AriaCardiacEmergencyCountdown.honestDialCopy)
                    .font(ForgeType.Compact.micro)
                    .multilineTextAlignment(.center)
                Button("Call 911") {
                    WatchCardiacEmergencyBridge.dial911()
                }
                .tint(.red)
                Button("I'm OK — Cancel") {
                    WatchCardiacEmergencyBridge.cancelCountdown()
                }
            }
            .padding(8)
        }
        .background(Color.red.opacity(0.92))
    }

    private var vitalSummary: String {
        let values = emergency.provenance.values.map { String(($0).forgeRoundedInt) }.joined(separator: ", ")
        let stamp = ISO8601DateFormatter().string(from: emergency.provenance.sampledAt)
        let valueText = values.isEmpty ? emergency.kind.rawValue : "\(values) \(emergency.provenance.unit)"
        return "\(valueText) · \(emergency.provenance.source) · \(stamp)"
    }
}

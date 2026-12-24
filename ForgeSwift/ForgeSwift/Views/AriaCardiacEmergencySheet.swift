import SwiftUI
import ForgeCore

struct AriaCardiacEmergencyBanner: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        if let emergency = store.health.activeCardiacEmergency {
            Button {
                store.health.cardiacEmergencySheetPresented = true
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(emergency.title)
                        .font(ForgeType.bodyStrong)
                        .foregroundStyle(Color.white)
                    Text(emergency.provenance.summaryLine)
                        .font(ForgeType.caption(12))
                        .foregroundStyle(Color.white.opacity(0.86))
                    Text("\(store.health.cardiacCountdownRemaining)s check-in. Tap for Call 911. iPhone asks you to confirm.")
                        .font(ForgeType.caption(12))
                        .foregroundStyle(Color.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.red.opacity(0.88), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cardiac emergency. \(emergency.title)")
        }
    }
}

struct AriaCardiacEmergencySheet: View {
    @EnvironmentObject var store: AppStore
    let emergency: AriaCardiacEmergency

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(emergency.title)
                        .font(ForgeType.title)
                    Text("\(store.health.cardiacCountdownRemaining)")
                        .font(ForgeType.metric(56))
                        .monospacedDigit()
                        .accessibilityLabel("\(store.health.cardiacCountdownRemaining) seconds remaining")
                    Text(emergency.body)
                        .font(ForgeType.body)
                    Text(emergency.provenance.summaryLine)
                        .font(ForgeType.caption(13))
                        .foregroundStyle(Color.textSecondary)
                    Text(emergency.honestLimitation)
                        .font(ForgeType.body)
                    Text(AriaCardiacEmergencyCountdown.honestDialCopy)
                        .font(ForgeType.body)
                    if store.health.unacknowledgedCardiacEscalation {
                        Text("The check-in countdown ended without I'm OK. Forge opened the 911 dialer. iPhone still asks you to confirm.")
                            .font(ForgeType.body)
                    }
                    Text(AriaCardiacEmergencyCopy.symptomCheck)
                        .font(ForgeType.body)

                    Button {
                        AriaSafetyDialer.dial("911")
                        store.safetyEscalationAchieved()
                    } label: {
                        Text("Call 911")
                            .font(ForgeType.bodyStrong)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHint("Opens the phone dialer. iPhone asks you to confirm before calling.")

                    Button {
                        store.health.cardiacEmergencySheetPresented = false
                        store.openChat(with: emergency.chatOpener, voice: true, isProactive: false)
                    } label: {
                        Text("Check symptoms with ARIA")
                            .font(ForgeType.bodyStrong)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.chipFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button("I'm OK — Cancel") {
                        store.acknowledgeCardiacEmergency()
                    }
                    .font(ForgeType.bodyStrong)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .padding(20)
            }
            .navigationTitle("Cardiac alert")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

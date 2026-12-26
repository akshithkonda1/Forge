import SwiftUI
import LocalAuthentication
import ForgeCore

extension MenstrualHealthView {

    /// Shown for male / supporter-only profiles. Strictly reads ONLY from
    /// `activePartnerSharedState` (`PartnerCycleSharing.shared.receivedDigests`),
    /// never unshared personal snapshots, raw logs, or unshared predictions.
    @ViewBuilder
    var partnerOnlySupporterContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            if sharing.receivedDigests.count > 1 {
                sharedPeopleStrip
            }

            switch activePartnerSharedState {
            case .shared(_, let ownerName, let role, let digest, let ariaPartnerGuidance):
                partnerSharedAriaCard(ownerName: ownerName, guidance: ariaPartnerGuidance)
                SupporterDigestView(
                    digest: digest,
                    lens: PartnerSupportLens(
                        role: role,
                        supporterSex: store.profile.userProfile.biologicalSex
                    ),
                    personName: ownerName
                )
                partnerSharedRefreshCard(
                    title: "Shared by \(ownerName)",
                    subtitle: "Only what \(ownerName) chose to share appears here. She can change tiers, pause, or stop sharing anytime."
                )

            case .sharingPaused(let ownerName):
                partnerPausedCard(ownerName: ownerName)

            case .waitingForShare:
                partnerWaitingForShareCard
            }

            privacyShieldBanner

            Text(PartnerSupportBrief.disclaimer)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    var sharedPeopleStrip: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeSectionHeader(title: "SHARED WITH YOU")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ForgeLayout.chipGap) {
                    ForEach(sharing.receivedDigests) { received in
                        let isSelected: Bool = {
                            if let selectedSharedOwnerID {
                                return received.id == selectedSharedOwnerID
                            }
                            return received.id == sharing.receivedDigests.first?.id
                        }()
                        ForgeChipButton(
                            label: received.ownerName,
                            icon: received.role.icon,
                            energy: .indigo,
                            selected: isSelected
                        ) {
                            selectedSharedOwnerID = received.id
                        }
                    }
                }
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.vertical, FDS.Spacing.sm)
            }
            .padding(.horizontal, -ForgeLayout.screenInset)
        }
    }

    func partnerSharedAriaCard(ownerName: String, guidance: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .center) {
                ARIAIdentityMark(
                    state: .idle,
                    mood: .calm,
                    size: 36,
                    amplitude: 0.22,
                    showsPresence: true
                )
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("ARIA PARTNER GUIDANCE")
                        .forgeSectionLabel(tint: .indigo)
                    Text("How to support \(ownerName) today")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(guidance)
                .font(ForgeType.ariaVoice)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()

            ForgePrimaryButton(
                title: "Ask ARIA how to show up",
                icon: "message.fill",
                accent: .ember
            ) {
                let prompt = cycleStore.ariaChatPromptForCycle(isPartner: true)
                    ?? "Help me support \(ownerName) thoughtfully today based on what she chose to share."
                store.openChat(with: prompt, voice: false)
            }
        }
        .forgeContentCard(tint: .indigo)
        .privacySensitive()
        .accessibilityElement(children: .contain)
    }

    func partnerSharedRefreshCard(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "checkmark.shield.fill", tint: .vitality)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(subtitle)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking for updates…" : "Refresh shared updates",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .vitality)
    }

    func partnerPausedCard(ownerName: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "pause.circle.fill", tint: .steel, diameter: 56)
            Text("\(ownerName) paused sharing")
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("She keeps full control over what is visible here. Nothing is shown while updates are paused — check back when she resumes.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking…" : "Check for updates",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .steel)
    }

    var partnerWaitingForShareCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "lock.shield.fill", tint: .indigo, diameter: 56)
            Text("Only visible when she shares it with you")
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("Forge protects her cycle privacy completely. You will only see supportive guidance here after your partner explicitly chooses to share from her Cycle Health page.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("HOW PARTNER SHARING WORKS")
                    .forgeSectionLabel(tint: .indigo)
                    .accessibilityAddTraits(.isHeader)
                partnerShareStep(
                    number: 1,
                    text: "She opens Cycle Health → Support → Invite someone to support me on her iPhone."
                )
                partnerShareStep(
                    number: 2,
                    text: "She picks how much to share — supportive cues only, never private notes, symptoms, or raw logs."
                )
                partnerShareStep(
                    number: 3,
                    text: "Once she shares, her supportive digest and ARIA partner guidance appear right here."
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell()

            ForgeSecondaryButton(
                title: isRefreshingShared ? "Checking…" : "Check for shared invite",
                icon: "arrow.triangle.2.circlepath",
                accent: .indigo,
                isLoading: isRefreshingShared
            ) {
                refreshSharedPartnerDigests()
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    func partnerShareStep(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            Text("\(number)")
                .font(HomeType.label)
                .monospacedDigit()
                .foregroundStyle(Color.indigo)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.indigo.opacity(0.16)))
                .accessibilityHidden(true)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }

    func refreshSharedPartnerDigests() {
        guard !isRefreshingShared else { return }
        isRefreshingShared = true
        Task {
            await cycleStore.syncSharedPeriodFinished()
            isRefreshingShared = false
            showToast(
                cycleStore.hasSharedPartnerDigest
                    ? "Shared support updated"
                    : "No active partner share yet"
            )
        }
    }

    // MARK: Partner / support

    var partnerContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            // A digest someone shared with this user comes first, above anything
            // logged locally. It is the only part of this pane that is actually
            // *from them* rather than the user's own notes about them, so it
            // outranks a guess assembled from manual entries.
            sharedWithMeSection

            shareSupportCard

            if !cycleStore.settings.enabled {
                myCycleOptInCard
            }

            peopleStrip

            if cycleStore.supportedPeople.isEmpty {
                partnerEnableCard
            } else if !cycleStore.partnerSettings.enabled {
                partnerEnableCard
            } else if !cycleStore.partnerSettings.consentAcknowledged {
                partnerConsentCard
            } else {
                partnerPhaseHero
                if let brief = cycleStore.partnerSupportBrief {
                    partnerSupportCard(brief)
                }
                partnerLogger
                partnerSettingsCard
                Text(PartnerSupportBrief.disclaimer)
                    .font(HomeType.body)
                    .foregroundColor(.textTertiary)
                    .forgeWrapping()
            }
        }
    }

    /// Support is help-someone. My cycle is *this body*. Males can opt in
    /// anytime without redoing onboarding.
    var myCycleOptInCard: some View {
        Button {
            ForgeHaptics.play(.selection)
            pane = .me
        } label: {
            actionRowLabel(
                icon: "checkmark.seal.fill",
                tint: .vitality,
                title: "This is my cycle — turn on tracking",
                subtitle: isCyclePhysiologyProfile
                    ? "Open My cycle to enable your log."
                    : "Cycle tracking is for the person whose cycle it is. You can opt in anytime. Support stays here for helping someone else."
            )
            .forgeContentCard(tint: .vitality)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Switches to My cycle")
    }

    /// Partner, daughter, sister — each is a chip, not a rewrite of the last one.
    @ViewBuilder
    var peopleStrip: some View {
        if !cycleStore.supportedPeople.isEmpty {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeSectionHeader(title: "PEOPLE YOU SUPPORT")
                // Edge-bleed rail: chips scroll to the screen edge, not the page inset.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ForgeLayout.chipGap) {
                        ForEach(cycleStore.supportedPeople) { person in
                            ForgeChipButton(
                                label: person.displayName,
                                icon: person.role.icon,
                                energy: .indigo,
                                selected: cycleStore.selectedPersonId == person.id
                            ) {
                                cycleStore.selectPerson(person.id)
                            }
                        }
                        ForgeChipButton(label: "Add", icon: "plus", energy: .indigo) {
                            showAddPerson = true
                        }
                    }
                    .padding(.horizontal, ForgeLayout.screenInset)
                    .padding(.vertical, FDS.Spacing.sm)
                }
                .padding(.horizontal, -ForgeLayout.screenInset)
            }
        }
    }

    /// Renders a digest received through CloudKit sharing.
    ///
    /// Note what is passed in: a `PartnerCycleDigest`, never `partnerSnapshot`.
    /// The local Support pane below is the user's *own* notes about someone —
    /// they typed it, so there is nothing to withhold. This section is the other
    /// direction, and it is the one that has to be redacted.
    @ViewBuilder
    var sharedWithMeSection: some View {
        // One block per person. A supporter can hold shares from more than one
        // sharer — a partner and a daughter, say — and each gets its own lens,
        // because the role decides whether intimate material appears at all.
        ForEach(sharing.receivedDigests) { received in
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                SupporterDigestView(
                    digest: received.digest,
                    // The role comes from the share, not from local settings.
                    lens: PartnerSupportLens(
                        role: received.role,
                        supporterSex: store.profile.userProfile.biologicalSex
                    ),
                    personName: received.ownerName
                )
                if !received.digest.periodFinished {
                    ForgeSecondaryButton(
                        title: "Mark \(received.ownerName)'s period finished",
                        icon: "checkmark.circle.fill",
                        accent: .vitality
                    ) {
                        cycleStore.adoptReceivedDigests([received])
                        if let person = cycleStore.personBound(to: received.id) {
                            cycleStore.selectPerson(person.id)
                            let msg = cycleStore.logPartnerPeriodEnd(personId: person.id)
                            cycleStore.refresh(from: store)
                            showToast(msg, haptic: false)
                        }
                    }
                }
            }
        }
    }

    var partnerEnableCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeIconWell(systemImage: "heart.circle.fill", tint: .indigo, diameter: 56)
            Text(cycleStore.supportedPeople.isEmpty
                 ? "Support someone you love"
                 : "Turn support back on")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text("Partners, daughters, family, friends — each person is their own. Log what they share; ARIA coaches you in that role, not through one romantic lens.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            Text(CyclePrivacy.shortPromise)
                .font(HomeType.body)
                .foregroundStyle(Color.vitality)
                .forgeWrapping()
            rolePicker
            ForgePrimaryButton(title: "Continue", accent: .ember) {
                if cycleStore.supportedPeople.isEmpty || cycleStore.selectedPerson == nil {
                    _ = cycleStore.addSupportedPerson(
                        name: partnerNameDraft,
                        role: supportRole,
                        relationshipLabel: supportRole.suggestedLabels.first ?? "partner",
                        consentAcknowledged: false
                    )
                } else {
                    cycleStore.updatePartnerSettings {
                        $0.enabled = true
                        $0.shareWithAria = false
                        $0.supportRole = supportRole
                        $0.relationshipLabel = supportRole.suggestedLabels.first ?? "partner"
                    }
                }
                partnerRelDraft = supportRole.suggestedLabels.first ?? "partner"
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    var rolePicker: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("WHO")
                .forgeSectionLabel()
                .accessibilityAddTraits(.isHeader)
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(CycleSupportRole.selectableRoles) { role in
                    ForgeChipButton(
                        label: role.shortLabel,
                        icon: role.icon,
                        energy: .indigo,
                        selected: supportRole == role
                    ) {
                        supportRole = role
                        partnerRelDraft = role.suggestedLabels.first ?? partnerRelDraft
                    }
                }
            }
        }
    }

    var partnerConsentCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text(supportRole == .child ? "Care first" : "Consent first")
                .font(HomeType.sessionTitle)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            Text(
                supportRole == .child
                    ? "Only track what fits your caregiver role — preferably with her knowledge. Period starts are enough."
                    : "Only log what they’re comfortable sharing. Starts alone unlock strong support coaching."
            )
            .font(HomeType.body)
            .foregroundColor(.textSecondary)
            .forgeWrapping()
            rolePicker
            partnerTextField(supportRole == .child ? "Name (optional)" : "Name (optional)", text: $partnerNameDraft)
            partnerTextField(
                supportRole == .child ? "Label (daughter / child…)" : "Label (partner / wife…)",
                text: $partnerRelDraft
            )

            ForgePrimaryButton(
                title: supportRole == .child ? "I’m supporting as a parent" : "I have their okay",
                accent: .ember
            ) {
                cycleStore.updatePartnerSettings {
                    $0.consentAcknowledged = true
                    $0.partnerName = partnerNameDraft
                    $0.supportRole = supportRole
                    $0.relationshipLabel = partnerRelDraft.isEmpty
                        ? (supportRole.suggestedLabels.first ?? "partner")
                        : partnerRelDraft
                    $0.shareWithAria = false
                }
                ForgeHaptics.play(.success)
            }
        }
        .forgeContentCard(tint: .indigo)
    }

    /// Single-line field in the shared inner well, 44 pt tall.
    func partnerTextField(_ placeholder: String, text: Binding<String>) -> some View {
            TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(HomeType.body)
            .foregroundColor(.textPrimary)
            .frame(minHeight: ForgeUX.minTap)
            .padding(.horizontal, FDS.Spacing.md)
            .forgeWell(padding: 0)
            .accessibilityLabel(placeholder)
    }

    var partnerPhaseHero: some View {
        let snap = cycleStore.partnerSnapshot
        let heroColor = phaseColor(snap.phase)
        let name = cycleStore.partnerSettings.displayName
        let ringSize = ForgeLayout.scaledCap(partnerRingSize, base: 72)
        let percent = Int((cycleProgress(snap) * 100).rounded())
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                ForgeProgressRing(progress: percent, energy: heroColor, size: ringSize) {
                    Image(systemName: snap.phase.icon)
                        .font(ForgeFont.sans(18, weight: .semibold, relativeTo: .headline))
                        .foregroundStyle(heroColor)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name), \(snap.phase.label)")
                .accessibilityValue({
                    var parts = ["\(percent) percent through the cycle"]
                    if let day = snap.dayInCycle {
                        parts.append("day \(day)")
                    }
                    parts.append("\(Int(snap.confidence * 100)) percent confidence")
                    return parts.joined(separator: ", ")
                }())
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(name)
                        .forgeSectionLabel(tint: heroColor)
                    Text(snap.stage == .unknown ? snap.phase.label : snap.stage.partnerLabel(name: name))
                        .font(HomeType.sessionTitle)
                        .foregroundColor(.textPrimary)
                        .forgeWrapping()
                    if let day = snap.dayInCycle {
                        Text("Day \(day) · \(Int(snap.confidence * 100))% confidence")
                            .font(HomeType.body)
                            .foregroundColor(.textSecondary)
                            .forgeWrapping()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The transition itself is the useful signal for a supporter.
            if snap.stage == .postPeriod, let since = snap.daysSincePeriodEnd, since <= 2 {
                Label(
                    since == 0 ? "Finished today — back to everyday support"
                               : "Finished \(since == 1 ? "yesterday" : "\(since) days ago") — back to everyday support",
                    systemImage: "arrow.uturn.forward.circle.fill"
                )
                .font(HomeType.body)
                .foregroundStyle(Color.vitality)
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
            }
            if let next = snap.nextPeriod {
                Text("Next period window · \(shortDate(next.earliestDayKey)) – \(shortDate(next.latestDayKey))")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            ForgePrimaryButton(title: "Ask ARIA how to show up", icon: "message.fill", accent: .ember) {
                let role = cycleStore.partnerSettings.resolvedRole
                let prompt = role == .child
                    ? "Help me support my daughter \(name) — \(snap.phase.label). What should I do?"
                    : "Help me support \(name) — \(snap.phase.label). What should I do?"
                store.openChat(with: prompt, voice: false)
            }
        }
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    func partnerSupportCard(_ brief: PartnerSupportBrief) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(brief.role == .child ? "PARENT PLAYBOOK" : "HOW YOU SHOW UP")
            Text(brief.headline)
                .font(HomeType.status)
                .foregroundColor(.textPrimary)
                .forgeWrapping()
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(brief.supportMoves.prefix(4), id: \.self) { line in
                    ForgeBulletRow(text: line, tint: .vitality)
                }
            }
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Ease off")
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(brief.avoidMoves.prefix(3), id: \.self) { line in
                    ForgeBulletRow(text: line, tint: .textTertiary)
                }
            }
            Text(brief.communicationTip)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
        }
        .forgeContentCard(tint: .vitality)
    }

    var partnerLogger: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("LOG FOR \(cycleStore.partnerSettings.displayName.uppercased())")
            Text("Confirming their start keeps support predictions sharp — history is retained.")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            flowSelector(selection: $partnerFlow, accent: Color.indigo)

            ForgeSecondaryButton(title: "Their period started", icon: "flag.fill", accent: .indigo) {
                cycleStore.logPartnerPeriodStart(flow: partnerFlow == .none ? .medium : partnerFlow)
                showToast(cycleStore.lastModelUpdateMessage ?? "Logged · support model refreshed", haptic: false)
            }

            partnerLoggerPair
        }
        .forgeContentCard(tint: .indigo)
    }

    var partnerLoggerPair: some View {
        let isPeriod = cycleStore.partnerSnapshot.stage == .period
        return ForgeAdaptiveStack(spacing: ForgeLayout.tileGap, threshold: .xLarge) {
            // Without this, support coaching had no way to leave period mode — it sat
            // there until the median bleed length elapsed, regardless of reality.
            ForgeSecondaryButton(title: "Their period finished", icon: "checkmark.circle.fill", accent: .vitality) {
                let msg = cycleStore.logPartnerPeriodEnd()
                cycleStore.refresh(from: store)
                showToast(msg, haptic: false)
            }
            .disabled(!isPeriod)
            .opacity(isPeriod ? 1 : 0.45)

            ForgeSecondaryButton(title: "Save today", accent: .steel) {
                cycleStore.logPartnerToday(flow: partnerFlow)
                ForgeHaptics.play(.success)
                showToast("Saved today for \(cycleStore.partnerSettings.displayName)", haptic: false)
            }
        }
    }

    var partnerSettingsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("SETTINGS")
            rolePicker
            partnerTextField("Name", text: $partnerNameDraft)
            partnerTextField("Relationship label", text: $partnerRelDraft)
            ForgeSecondaryButton(title: "Save", accent: .indigo) {
                cycleStore.updatePartnerSettings {
                    $0.partnerName = partnerNameDraft
                    $0.supportRole = supportRole
                    $0.relationshipLabel = partnerRelDraft.isEmpty
                        ? (supportRole.suggestedLabels.first ?? "partner")
                        : partnerRelDraft
                }
            }
            partnerSettingToggles
            ForgeSecondaryButton(
                title: "Remove \(cycleStore.partnerSettings.displayName)",
                icon: "person.crop.circle.badge.minus",
                accent: .danger
            ) {
                confirmRemovePerson = true
            }
        }
        .forgeContentCard()
    }

    var partnerSettingToggles: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            settingToggle(
                "ARIA reads this on this iPhone",
                subtitle: CyclePrivacy.ariaShareLine + " Never uploaded to Forge. Claude/Grok do not get their chart.",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.partnerSettings.shareWithAria },
                    set: { v in cycleStore.updatePartnerSettings { $0.shareWithAria = v } }
                )
            )
            settingToggle(
                "Support tracking on",
                tint: .ember,
                isOn: Binding(
                    get: { cycleStore.partnerSettings.enabled },
                    set: { v in
                        cycleStore.updatePartnerSettings {
                            $0.enabled = v
                            if !v { $0.consentAcknowledged = false }
                        }
                    }
                )
            )
        }
    }

    // MARK: Actions
}

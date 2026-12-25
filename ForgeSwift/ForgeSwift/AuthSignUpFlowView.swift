import SwiftUI
import ForgeCore

// MARK: - Immersive Sign Up

/// Multi-beat identity → goal → account. Designed to feel like meeting a coach who will remember you.
struct AuthSignUpFlowView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step: SignUpStep = .identity
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var spark: SignUpSpark = .buildMuscle
    @State private var email = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var showEmailForm = false
    @State private var awaitingCode = false
    @State private var confirmCode = ""
    @State private var pendingPassword = ""
    @State private var codeDestination = ""
    @State private var celebrate = false
    @State private var appeared = false
    @State private var completionTask: Task<Void, Never>?
    @FocusState private var nameFocus: NameFieldFocus?
    @FocusState private var accountFieldFocus: String?

    private enum NameFieldFocus: Hashable { case first, last }

    enum SignUpStep: Int, CaseIterable {
        case identity, spark, account

        var title: String {
            switch self {
            case .identity: return "Your name"
            case .spark: return "Your goal"
            case .account: return "Your account"
            }
        }

        var progress: Double {
            Double(rawValue + 1) / Double(SignUpStep.allCases.count)
        }
    }

    enum SignUpSpark: String, CaseIterable, Identifiable {
        case buildMuscle, loseFat, energy, performance, recovery

        var id: String { rawValue }

        var label: String {
            switch self {
            case .buildMuscle: return "Build muscle"
            case .loseFat: return "Lose fat"
            case .energy: return "More energy"
            case .performance: return "Perform better"
            case .recovery: return "Recharge smarter"
            }
        }

        var detail: String {
            switch self {
            case .buildMuscle: return "Progressive strength + protein"
            case .loseFat: return "A lighter intake on hard days"
            case .energy: return "Sleep and the shape of the day"
            case .performance: return "Train when the day can take it"
            case .recovery: return "Sleep, cycle, and wind-down"
            }
        }

        var icon: String {
            switch self {
            case .buildMuscle: return "dumbbell.fill"
            case .loseFat: return "figure.walk"
            case .energy: return "bolt.fill"
            case .performance: return "trophy.fill"
            case .recovery: return "heart.fill"
            }
        }

        var accent: Color {
            switch self {
            case .buildMuscle: return Color.ember
            case .loseFat: return Color.amber
            case .energy: return Color.steel
            case .performance: return Color.aurora
            case .recovery: return Color.vitality
            }
        }

        var onboardingGoal: OnboardingFitnessGoal {
            switch self {
            case .buildMuscle: return .buildMuscle
            case .loseFat: return .loseWeight
            case .energy: return .betterSleep
            case .performance: return .athleticPerformance
            case .recovery: return .reducStress
            }
        }
    }

    var body: some View {
        ZStack {
            PremiumAtmosphere(
                accent: spark.accent,
                secondary: ForgeProgressChrome.plate,
                intensity: 0.85
            )
            .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.4), value: spark)

            VStack(spacing: 0) {
                topBar

                Group {
                    switch step {
                    case .identity: identityStep
                    case .spark: sparkStep
                    case .account: accountStep
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(step)
                .transition(stepTransition)
                .animation(stepAnimation, value: step)
            }

            if celebrate {
                SignUpCelebrationOverlay(name: firstName.trimmingCharacters(in: .whitespaces))
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : ForgeMotion.gentle) { appeared = true }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, step == .identity, nameFocus == nil else { return }
            nameFocus = .first
        }
        .onDisappear {
            completionTask?.cancel()
            completionTask = nil
        }
        .onChange(of: errorMessage) { _, message in
            if let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private var stepAnimation: Animation? {
        reduceMotion ? nil : ForgeMotion.smooth
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }

    // MARK: Chrome

    /// One row: a 44 pt back (or close on the first step) and the progress bar.
    private var topBar: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            if step != .identity { navButton }
            progressBar
            if step == .identity { navButton }
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, ForgeLayout.screenTop)
        .padding(.bottom, ForgeLayout.rowGap)
    }

    private var navButton: some View {
        ForgeIconButton(
            systemImage: step == .identity ? "xmark" : "chevron.left",
            accessibilityLabel: step == .identity ? "Close" : "Back",
            tinted: false
        ) {
            goBack()
        }
    }

    private func goBack() {
        if step == .identity {
            dismiss()
        } else {
            withAnimation(stepAnimation) {
                step = SignUpStep(rawValue: step.rawValue - 1) ?? .identity
                showEmailForm = false
            }
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.trackFill)
                Capsule()
                    .fill(Color.paper)
                    .frame(width: max(12, geo.size.width * step.progress))
                    .animation(reduceMotion ? nil : ForgeMotion.smooth, value: step)
            }
        }
        .frame(height: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.title)
        .accessibilityValue("\(step.rawValue + 1) of \(SignUpStep.allCases.count)")
    }

    // MARK: Step 1 — Identity

    private var identityStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: ForgeLayout.groupBreak) {
                heroCopy(
                    kicker: "Who are you?",
                    title: "What should ARIA call you?",
                    body: "Preferred name is what you'll hear in coaching. Last name is optional and stays on your profile."
                )

                nameFields

                VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                    // Quiet trust cues — no vanity Day-0 stats strip
                    Text("About 90 seconds · Private by design")
                        .font(ForgeFont.sans(.footnote))
                        .foregroundColor(.textTertiary)

                    primaryButton(
                        title: "Continue",
                        enabled: nameIsValid,
                        icon: "arrow.right"
                    ) {
                        advanceFromIdentity()
                    }
                }
            }
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.bottom, ForgeLayout.scrollBottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var nameIsValid: Bool {
        (2...32).contains(trimmedName.count)
    }

    private var identityValidationMessage: String? {
        let count = trimmedName.count
        if count == 1 { return "Enter at least 2 characters so ARIA can use your name." }
        if count > 32 { return "Keep your preferred name under 32 characters (\(count)/32)." }
        return nil
    }

    private var firstNameStrokeColor: Color {
        if identityValidationMessage != nil { return Color.warning }
        if nameIsValid { return Color.paper.opacity(0.35) }
        if nameFocus == .first { return Color.ember.opacity(0.32) }
        return Color.clear
    }

    private func advanceFromIdentity() {
        guard nameIsValid else { return }
        nameFocus = nil
        withAnimation(stepAnimation) { step = .spark }
    }

    private var nameFields: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                Text("PREFERRED NAME")
                    .forgeSectionLabel()
                firstNameField
            }

            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                Text("LAST NAME (OPTIONAL)")
                    .forgeSectionLabel()
                lastNameField
            }

            if let identityValidationMessage {
                Text(identityValidationMessage)
                    .font(HomeType.body)
                    .foregroundColor(.warning)
                    .forgeWrapping()
            } else if nameIsValid {
                nameConfirmation
            }
        }
    }

    private var firstNameField: some View {
        TextField("Maya", text: $firstName)
            .accessibilityLabel("First name")
            .focused($nameFocus, equals: .first)
            .textContentType(.givenName)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { nameFocus = .last }
            .font(FDS.TypeScale.Dynamic.pageTitle)
            .foregroundColor(.textPrimary)
            .padding(.horizontal, ForgeLayout.compactCardPadding)
            .padding(.vertical, ForgeLayout.tilePadding)
            .frame(minHeight: 48)
            .forgeInsetTile(radius: FDS.Radius.lg)
            .overlay(
                RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                    .strokeBorder(firstNameStrokeColor, lineWidth: 1.5)
            )
    }

    private var lastNameField: some View {
        TextField("Optional", text: $lastName)
            .accessibilityLabel("Last name, optional")
            .focused($nameFocus, equals: .last)
            .textContentType(.familyName)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(nameIsValid ? .continue : .done)
            .onSubmit { advanceFromIdentity() }
            .font(FDS.TypeScale.Dynamic.title)
            .foregroundColor(.textPrimary)
            .padding(.horizontal, ForgeLayout.compactCardPadding)
            .padding(.vertical, ForgeLayout.tilePadding)
            .frame(minHeight: 48)
            .forgeInsetTile(radius: FDS.Radius.lg)
            .overlay(
                RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                    .strokeBorder(nameFocus == .last ? Color.ember.opacity(0.32) : Color.clear, lineWidth: 1.5)
            )
    }

    private var nameConfirmation: some View {
        HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.vitality)
                .accessibilityHidden(true)
            Text("ARIA will call you \(trimmedName).")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
        }
        .transition(.opacity)
    }

    // MARK: Step 2 — Your goal

    private var sparkStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: ForgeLayout.groupBreak) {
                heroCopy(
                    kicker: "Nice to meet you, \(trimmedName).",
                    title: "\(trimmedName), what should we start with?",
                    body: "Pick one focus. You can change it later — this just helps today’s session fit you.",
                    kickerIsLabel: false
                )

                VStack(spacing: ForgeLayout.rowGap) {
                    ForEach(SignUpSpark.allCases) { option in
                        sparkRow(option)
                    }
                }

                primaryButton(
                    title: "Continue",
                    enabled: true,
                    icon: "arrow.right"
                ) {
                    withAnimation(stepAnimation) { step = .account }
                }
            }
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.bottom, ForgeLayout.scrollBottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func sparkRow(_ option: SignUpSpark) -> some View {
        let isSelected = spark == option
        return Button {
            ForgeHaptics.play(.selection)
            withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { spark = option }
        } label: {
            sparkRowLabel(option, isSelected: isSelected)
        }
        .buttonStyle(ForgePressStyle(scale: 0.97))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sparkRowLabel(_ option: SignUpSpark, isSelected: Bool) -> some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: option.icon, tint: option.accent)

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(option.label)
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                    .lineLimit(2)
                Text(option.detail)
                    .font(HomeType.body)
                    .foregroundColor(.textTertiary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: FDS.Icon.xl))
                .foregroundStyle(isSelected ? option.accent : Color.chipBorder)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, ForgeLayout.compactCardPadding)
        .padding(.vertical, ForgeLayout.tilePadding)
        .frame(minHeight: ForgeUX.minTap)
        .background(isSelected ? option.accent.opacity(0.12) : Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                .strokeBorder(
                    isSelected ? option.accent.opacity(0.28) : Color.borderHairline,
                    lineWidth: isSelected ? 1 : ForgeUX.hairline
                )
        )
    }

    // MARK: Step 3 — Account

    private var accountStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: ForgeLayout.groupBreak) {
                heroCopy(
                    kicker: "YOUR ACCOUNT",
                    title: "Save this so I remember you, \(trimmedName).",
                    body: "One tap. Then a few questions — Apple Health optional — and a first session that fits."
                )

                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    sparkSummary
                    accountActions
                    testerButton
                    legalNote
                }
            }
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.bottom, ForgeLayout.scrollBottomClearance)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var sparkSummary: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: spark.icon, tint: spark.accent)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text("Starting with")
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
                Text(spark.label)
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .forgeContentCard(tint: spark.accent, padding: ForgeLayout.compactCardPadding)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var accountActions: some View {
        if awaitingCode {
            verifyCodeBlock
        } else if ForgeAuthClient.shared.offersLocalAccount {
            localEntryBlock
        } else if !showEmailForm {
            entryBlock
        } else {
            emailFormBlock
        }
    }

    private var entryBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            errorText

            primaryButton(
                title: "Continue with email",
                enabled: true,
                icon: "envelope.fill"
            ) {
                withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { showEmailForm = true }
            }

            Text("Apple and Google sign-up will appear here when connected for this build.")
                .font(ForgeFont.sans(.footnote))
                .foregroundColor(.textTertiary)
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .frame(maxWidth: .infinity)
        }
    }

    /// No Cognito in this build, so the account is this iPhone. Email sign-up
    /// takes this place once the Cognito ids are configured.
    private var localEntryBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            errorText

            primaryButton(
                title: "Start on this iPhone",
                enabled: true,
                icon: "iphone"
            ) {
                startOnThisIPhone()
            }

            Text("No account needed. Your profile and health data stay on this iPhone.")
                .font(ForgeFont.sans(.footnote))
                .foregroundColor(.textTertiary)
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .frame(maxWidth: .infinity)
        }
    }

    private var emailFormBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            authField("Email", text: $email, contentType: .emailAddress, secure: false)
            authField("Password (12+ · upper, lower, number, symbol)", text: $password, contentType: .newPassword, secure: true)

            errorText

            primaryButton(
                title: isBusy ? "Creating…" : "Create account",
                enabled: canSubmitEmail && !isBusy,
                icon: "arrow.right"
            ) {
                submitEmail()
            }

            textAction("Back") {
                withAnimation(reduceMotion ? nil : ForgeMotion.snappy) { showEmailForm = false }
            }
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let errorMessage {
            Text(errorMessage)
                .font(HomeType.body)
                .foregroundColor(.danger)
                .forgeWrapping()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var testerButton: some View {
        // Keep until Cognito is paired — remove when real auth ships.
        if ForgeAuthClient.shared.canUseDevOverride {
            ForgeSecondaryButton(title: "Continue as tester", accent: .steel) {
                continueAsTester()
            }
            .disabled(isBusy)
            .accessibilityHint("Debug tester login until Cognito is paired. Never ships in Release.")
        }
    }

    private var legalNote: some View {
        Text("By continuing you get lifestyle and fitness coaching, not medical care. ARIA is not a doctor. For emergencies, call 911.")
            .font(ForgeFont.sans(.footnote))
            .foregroundColor(.textTertiary)
            .multilineTextAlignment(.center)
            .forgeWrapping()
            .frame(maxWidth: .infinity)
    }

    // MARK: Shared UI

    private var trimmedName: String {
        firstName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmitEmail: Bool {
        email.contains("@") && CognitoPasswordPolicy.isValid(password)
    }

    private var verifyCodeBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("We emailed a confirmation code to \(codeDestination.isEmpty ? email : codeDestination).")
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
            authField("Confirmation code", text: $confirmCode, contentType: .oneTimeCode, secure: false)
            errorText
            primaryButton(
                title: isBusy ? "Confirming…" : "Confirm email",
                enabled: confirmCode.trimmingCharacters(in: .whitespaces).count >= 4 && !isBusy,
                icon: "checkmark"
            ) {
                submitConfirmation()
            }
            textAction("Use a different email") {
                awaitingCode = false
                confirmCode = ""
            }
        }
    }

    /// Eyebrow, title and body. A kicker that is a sentence ("Nice to meet
    /// you, Maya.") reads as a status line, not an uppercase label.
    private func heroCopy(
        kicker: String,
        title: String,
        body: String,
        kickerIsLabel: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                heroKicker(kicker, isLabel: kickerIsLabel)
                Text(title)
                    .font(FDS.TypeScale.Dynamic.pageTitle)
                    .foregroundColor(.textPrimary)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(body)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .forgeWrapping()
        }
    }

    @ViewBuilder
    private func heroKicker(_ kicker: String, isLabel: Bool) -> some View {
        if isLabel {
            Text(kicker)
                .forgeSectionLabel()
        } else {
            Text(kicker)
                .font(HomeType.status)
                .foregroundColor(.textSecondary)
        }
    }

    private func textAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            ForgeHaptics.play(.press)
            action()
        } label: {
            Text(title)
                .font(HomeType.body)
                .foregroundColor(.textSecondary)
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func primaryButton(
        title: String,
        enabled: Bool,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        ForgePrimaryButton(
            title: title,
            icon: icon,
            variant: .paper,
            isLoading: isBusy && enabled
        ) {
            action()
        }
        .disabled(!enabled)
    }

    private func authField(
        _ title: String,
        text: Binding<String>,
        contentType: UITextContentType,
        secure: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text(title)
                .forgeSectionLabel()
                .forgeWrapping()
            authFieldInput(title, text: text, contentType: contentType, secure: secure)
        }
    }

    private func authFieldInput(
        _ title: String,
        text: Binding<String>,
        contentType: UITextContentType,
        secure: Bool
    ) -> some View {
        let keyboard: UIKeyboardType = contentType == .oneTimeCode ? .numberPad : .emailAddress
        let isFocused = accountFieldFocus == title
        return Group {
            if secure {
                SecureField(title, text: text)
                    .textContentType(contentType)
                    .focused($accountFieldFocus, equals: title)
            } else {
                TextField(title, text: text)
                    .textContentType(contentType)
                    .textInputAutocapitalization(.never)
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .focused($accountFieldFocus, equals: title)
            }
        }
        .font(ForgeFont.sans(.body))
        .toolbar {
            // The one-time code pad has no Return key.
            if contentType == .oneTimeCode {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { accountFieldFocus = nil }
                }
            }
        }
        .foregroundColor(.textPrimary)
        .padding(.horizontal, ForgeLayout.compactCardPadding)
        .padding(.vertical, ForgeLayout.tilePadding)
        .frame(minHeight: 48)
        .forgeInsetTile(radius: FDS.Radius.md)
        .overlay(
            RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                .strokeBorder(isFocused ? Color.ember.opacity(0.35) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: Actions

    private func continueAsTester() {
        isBusy = true
        errorMessage = nil
        do {
            seedDraft(name: trimmedName)
            let session = try ForgeAuthClient.shared.continueAsTester()
            complete(with: session)
        } catch {
            errorMessage = "Tester account is off. It only exists in debug builds pointed at a dev API."
            isBusy = false
        }
    }

    private func startOnThisIPhone() {
        isBusy = true
        errorMessage = nil
        do {
            seedDraft(name: trimmedName)
            let session = try ForgeAuthClient.shared.startLocalAccount(displayName: trimmedName)
            complete(with: session)
        } catch let error as ForgeAuthError {
            errorMessage = error.userMessage
            isBusy = false
        } catch {
            errorMessage = "Couldn’t save your profile on this iPhone. Try again."
            isBusy = false
        }
    }

    private func submitEmail() {
        guard canSubmitEmail else { return }
        isBusy = true
        errorMessage = nil
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        Task {
            do {
                guard ForgeAuthClient.shared.config.cognitoConfigured else {
                    errorMessage = ForgeAuthClient.shared.canUseDevOverride
                        ? "Cognito isn’t configured. Use Continue as tester."
                        : "Sign-up isn’t configured for this build."
                    isBusy = false
                    return
                }
                let result = try await ForgeAuthClient.shared.signUp(
                    email: trimmed,
                    password: password,
                    displayName: trimmedName
                )
                if result.userConfirmed {
                    let session = try await ForgeAuthClient.shared.signIn(email: trimmed, password: password)
                    seedDraft(name: trimmedName)
                    complete(with: session)
                } else {
                    pendingPassword = password
                    codeDestination = result.codeDestination ?? trimmed
                    awaitingCode = true
                    isBusy = false
                }
            } catch ForgeAuthError.cognitoNotConfigured {
                errorMessage = ForgeAuthClient.shared.canUseDevOverride
                    ? "Cognito isn’t configured. Use Continue as tester."
                    : "Sign-up isn’t configured for this build."
                isBusy = false
            } catch ForgeAuthError.cognitoRejected(let message) {
                errorMessage = message
                isBusy = false
            } catch {
                errorMessage = "Couldn’t reach the sign-up service."
                isBusy = false
            }
        }
    }

    private func submitConfirmation() {
        let code = confirmCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count >= 4 else { return }
        isBusy = true
        errorMessage = nil
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        Task {
            do {
                try await ForgeAuthClient.shared.confirmSignUp(email: trimmed, code: code)
                let session = try await ForgeAuthClient.shared.signIn(email: trimmed, password: pendingPassword)
                seedDraft(name: trimmedName)
                complete(with: session)
            } catch ForgeAuthError.cognitoRejected(let message) {
                errorMessage = message
                isBusy = false
            } catch {
                errorMessage = "Couldn’t confirm that code. Try again."
                isBusy = false
            }
        }
    }

    private func seedDraft(name: String) {
        var draft = store.tempOnboardingProfile
        draft.name = name
        draft.lastName = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.fitnessGoals.contains(spark.onboardingGoal) {
            draft.fitnessGoals = [spark.onboardingGoal]
        }
        store.tempOnboardingProfile = draft
    }

    private func complete(with session: ForgeAuthSession) {
        withAnimation(reduceMotion ? nil : ForgeMotion.gentle) { celebrate = true }
        ForgeHaptics.play(.success)
        completionTask?.cancel()
        let delayMs = reduceMotion ? 350 : 1150
        completionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            store.applyAuthSession(session, isNewAccount: true)
            if !trimmedName.isEmpty {
                store.profile.userProfile.name = [trimmedName, lastName.trimmingCharacters(in: .whitespacesAndNewlines)]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
            }
            let core = spark.onboardingGoal.coreGoal
            if !store.profile.userProfile.fitnessGoals.contains(core) {
                store.profile.userProfile.fitnessGoals = [core]
            }
            isBusy = false
            dismiss()
        }
    }
}

// MARK: - Celebration

private struct SignUpCelebrationOverlay: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 0.6
    @State private var opacity: Double = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                HStack {
                    Spacer(minLength: 0)
                    AuroraOrbView(
                        state: .idle,
                        amplitude: 0.5,
                        mood: .energized,
                        size: 88,
                        followPresence: false
                    )
                    .environment(\.forgeMinimalAnimation, true)
                    Spacer(minLength: 0)
                }
                .accessibilityHidden(true)

                ForgeMosaicStrip(
                    lit: Array(repeating: false, count: ForgeMosaicTracks.count),
                    energy: .ember
                )

                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Welcome")
                        .forgeSectionLabel()
                    Text(name.isEmpty ? "Let’s learn how you live." : "Nice to meet you, \(name).")
                        .font(FDS.TypeScale.Dynamic.pageTitle)
                        .foregroundColor(.textPrimary)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)
                }

                Text("ARIA will ask a few questions so today’s session fits you.")
                    .font(HomeType.body)
                    .foregroundColor(.textSecondary)
                    .forgeWrapping()
            }
            .forgeContentCard()
            .padding(.horizontal, ForgeLayout.screenInset)
            .scaleEffect(scale)
            .opacity(opacity)
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : ForgeMotion.gentle) {
                scale = 1
                opacity = 1
            }
        }
    }
}

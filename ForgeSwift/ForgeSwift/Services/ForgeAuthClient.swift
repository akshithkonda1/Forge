import Foundation
import ForgeCore

/// Phone-side auth. Cognito for real accounts; a device-only account while
/// Cognito isn't configured; a DEBUG tester session so device work does not
/// depend on AWS secrets.
@MainActor
final class ForgeAuthClient: ObservableObject {
    /// Set only after `shared`'s initializer returns. `AriaOperatingMode.resolve`
    /// must use this (or an explicit client). Reading `.shared` while the
    /// static initializer is still running waits on `dispatch_once` and traps
    /// (`EXC_BREAKPOINT` in `_dispatch_once_wait`).
    private(set) static var publishedShared: ForgeAuthClient?

    static let shared: ForgeAuthClient = {
        let client = ForgeAuthClient()
        publishedShared = client
        return client
    }()

    /// Nil while `shared` is still constructing. Session-aware operating-mode
    /// resolution uses this instead of the static addressor.
    static var sharedIfReady: ForgeAuthClient? { publishedShared }

    @Published private(set) var session: ForgeAuthSession?

    var config: ForgeAuthConfig

    /// User-facing switch. Ignored in Release and when the API environment is prod.
    var devOverrideEnabled: Bool {
        didSet { UserDefaults.standard.set(devOverrideEnabled, forKey: Self.overrideKey) }
    }

    var canUseDevOverride: Bool {
        ForgeAuthPolicy.devOverrideAllowed(userEnabled: devOverrideEnabled, config: config)
    }

    /// "Start on this iPhone". Release included; see `ForgeAuthPolicy.localAccountOffered`.
    var offersLocalAccount: Bool {
        ForgeAuthPolicy.localAccountOffered(config: config)
    }

    /// Something to sign back into: Cognito, or the DEBUG tester account.
    var offersSignIn: Bool {
        config.cognitoConfigured || canUseDevOverride
    }

    private static let overrideKey = "forge.auth.devOverride"
    private static let localUserIdKey = "forge.auth.localUserId"
    private static let sessionKey = "forge.aria.authSession"
    private let store: SecureStore

    init(
        config: ForgeAuthConfig = ForgeAuthConfig.fromInfoDictionary(Bundle.main.infoDictionary ?? [:]),
        store: SecureStore = KeychainStore()
    ) {
        self.config = config
        self.store = store
        #if DEBUG
        if UserDefaults.standard.object(forKey: Self.overrideKey) == nil {
            UserDefaults.standard.set(true, forKey: Self.overrideKey)
        }
        #endif
        self.devOverrideEnabled = UserDefaults.standard.bool(forKey: Self.overrideKey)
        self.session = try? store.value(ForgeAuthSession.self, forKey: Self.sessionKey)
        if config.apiBaseURL.host != nil, UserDefaults.standard.string(forKey: "forge.api.baseURL") == nil {
            UserDefaults.standard.set(config.apiBaseURL.absoluteString, forKey: "forge.api.baseURL")
        }
        // Never refresh operating mode from this initializer. `resolve()` used
        // to read `ForgeAuthClient.shared` and re-enter the static addressor.
        // `AppStore.restoreOnboardingState()` refreshes after `shared` is
        // published; other callers pass `self` into `refresh(using:)`.
        installTestReadySessionIfNeeded(refreshOperatingMode: false)
    }

    /// Xcode Device Hub (simulator or a plugged-in phone) and loopback API
    /// builds get a tester session so ARIA is Test-Ready on-device. Never
    /// clobbers a real Cognito session unless the API URL cannot work from
    /// the phone (`127.0.0.1`).
    @discardableResult
    func installTestReadySessionIfNeeded() -> ForgeAuthSession? {
        installTestReadySessionIfNeeded(refreshOperatingMode: true)
    }

    @discardableResult
    private func installTestReadySessionIfNeeded(refreshOperatingMode: Bool) -> ForgeAuthSession? {
        let allowed = ForgeAuthPolicy.devOverrideAllowed(
            userEnabled: devOverrideEnabled,
            config: config
        )
        let auto = ForgeAuthPolicy.shouldAutoInstallTester(
            allowed: allowed,
            xcodeLaunch: ForgeAuthPolicy.isXcodeDeviceHubLaunch,
            apiIsLoopback: config.apiIsLoopback
        )
        guard auto else { return session }
        if let current = session, current.mode == .cognito, !config.apiIsLoopback {
            return current
        }
        // Someone who chose "Start on this iPhone" keeps their own profile.
        if session?.mode == .local { return session }
        if session?.mode == .devOverride { return session }
        let minted = DevAuthOverride.session()
        try? persist(minted)
        if refreshOperatingMode {
            AriaOperatingMode.refresh(using: self)
        }
        return minted
    }

    func continueAsTester() throws -> ForgeAuthSession {
        guard canUseDevOverride else { throw ForgeAuthError.overrideDisabled }
        let minted = DevAuthOverride.session()
        try persist(minted)
        AriaOperatingMode.refresh(using: self)
        return minted
    }

    /// One device-only profile per install: signing out and starting again on
    /// this iPhone comes back to the same profile and chat instead of leaving
    /// them behind under an id nobody can reach.
    func startLocalAccount(displayName: String) throws -> ForgeAuthSession {
        guard offersLocalAccount else { throw ForgeAuthError.localAccountUnavailable }
        let defaults = UserDefaults.standard
        let userId = defaults.string(forKey: Self.localUserIdKey) ?? LocalDeviceAccount.newUserId()
        defaults.set(userId, forKey: Self.localUserIdKey)
        let minted = LocalDeviceAccount.session(userId: userId, displayName: displayName)
        try persist(minted)
        AriaOperatingMode.refresh()
        return minted
    }

    func signUp(email: String, password: String, displayName: String) async throws -> CognitoPasswordAuth.SignUpResult {
        // TODO(aws): fail closed until FORGEAWSLive is set after a real apply.
        guard config.awsLiveEnabled else { throw ForgeAuthError.cognitoNotConfigured }
        let request = try CognitoPasswordAuth.signUpRequest(
            region: config.cognitoRegion,
            clientId: config.cognitoClientId,
            username: email,
            password: password,
            name: displayName
        )
        let data: Data
        do {
            let (body, _) = try await URLSession.shared.data(for: request)
            data = body
        } catch {
            throw ForgeAuthError.network
        }
        return try CognitoPasswordAuth.parseSignUpResponse(data)
    }

    func confirmSignUp(email: String, code: String) async throws {
        // TODO(aws): fail closed until FORGEAWSLive is set after a real apply.
        guard config.awsLiveEnabled else { throw ForgeAuthError.cognitoNotConfigured }
        let request = try CognitoPasswordAuth.confirmSignUpRequest(
            region: config.cognitoRegion,
            clientId: config.cognitoClientId,
            username: email,
            code: code
        )
        let data: Data
        do {
            let (body, _) = try await URLSession.shared.data(for: request)
            data = body
        } catch {
            throw ForgeAuthError.network
        }
        try CognitoPasswordAuth.parseConfirmSignUpResponse(data)
    }

    func signIn(email: String, password: String) async throws -> ForgeAuthSession {
        // TODO(aws): fail closed until FORGEAWSLive is set after a real apply.
        guard config.awsLiveEnabled else { throw ForgeAuthError.cognitoNotConfigured }
        let request = try CognitoPasswordAuth.initiateAuthRequest(
            region: config.cognitoRegion,
            clientId: config.cognitoClientId,
            username: email,
            password: password
        )
        let data: Data
        do {
            let (body, _) = try await URLSession.shared.data(for: request)
            data = body
        } catch {
            throw ForgeAuthError.network
        }
        let result = try CognitoPasswordAuth.parseAuthResponse(data, email: email)
        let local = email.split(separator: "@").first.map(String.init) ?? "Athlete"
        let session = ForgeAuthSession(
            userId: result.userId,
            email: result.email,
            displayName: local.capitalized,
            provider: "email",
            accessToken: result.accessToken,
            idToken: result.idToken,
            refreshToken: result.refreshToken,
            mode: .cognito
        )
        try persist(session)
        return session
    }

    /// Renew the access token, once, without racing.
    ///
    /// Six services can hit a 401 at the same moment. Without a shared in-flight
    /// task each would start its own refresh, and Cognito would rotate the token
    /// out from under the others — so the first caller does the work and the rest
    /// await the same result.
    private var refreshTask: Task<ForgeAuthSession, Error>?

    @discardableResult
    func refreshSession() async throws -> ForgeAuthSession {
        if let existing = refreshTask { return try await existing.value }

        guard let current = session else { throw ForgeAuthError.signedOut }
        // Tester and device-only sessions have no Cognito behind them; renewing
        // is a no-op rather than an error.
        guard current.mode == .cognito else { return current }
        // TODO(aws): fail closed until FORGEAWSLive is set after a real apply.
        guard config.awsLiveEnabled else {
            signOut()
            throw ForgeAuthError.cognitoNotConfigured
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            signOut()
            throw ForgeAuthError.signedOut
        }

        let task = Task<ForgeAuthSession, Error> { [config] in
            let request = try CognitoPasswordAuth.refreshRequest(
                region: config.cognitoRegion,
                clientId: config.cognitoClientId,
                refreshToken: refreshToken
            )
            let data: Data
            do {
                let (body, _) = try await URLSession.shared.data(for: request)
                data = body
            } catch {
                throw ForgeAuthError.network
            }
            let result = try CognitoPasswordAuth.parseRefreshResponse(
                data, email: current.email, existingRefreshToken: refreshToken
            )
            var renewed = current
            renewed.accessToken = result.accessToken
            renewed.idToken = result.idToken
            renewed.refreshToken = result.refreshToken
            return renewed
        }
        refreshTask = task
        defer { refreshTask = nil }

        do {
            let renewed = try await task.value
            try persist(renewed)
            return renewed
        } catch {
            // A refresh token Cognito refuses is not a transient failure — it is
            // revoked or expired, and the only honest response is to sign out
            // rather than retry forever.
            if let authError = error as? ForgeAuthError,
               case .cognitoRejected = authError {
                signOut()
            }
            throw error
        }
    }

    /// Forget the device-only profile id so the next start is a new account.
    func eraseLocalIdentity() {
        UserDefaults.standard.removeObject(forKey: Self.localUserIdKey)
        signOut()
    }

    func signOut() {
        session = nil
        try? store.remove(Self.sessionKey)
        try? store.remove("forge.aria.authToken")
        // Topic affinity, familiarity and remembered facts are this session's,
        // not this device's. Carrying them across a sign-out would have ARIA
        // greeting the next person with the last one's bad knee.
        LocalTestingOrchestrator.shared.resetForNewSession()
    }

    /// Nil for a device-only session: it has no token to send.
    func authorizationHeader() -> String? {
        guard let session, session.mode != .local else { return nil }
        return session.authorizationHeader
    }

    private func persist(_ session: ForgeAuthSession) throws {
        self.session = session
        try store.setValue(session, forKey: Self.sessionKey)
        try store.set(session.accessToken, forKey: "forge.aria.authToken")
        AriaContextStore.shared.configure(userId: session.userId)
        // Fresh session, fresh local state and a fresh phrasing seed, so a
        // tester who signs in twice does not get a transcript they have already
        // read.
        LocalTestingOrchestrator.shared.resetForNewSession()
    }
}

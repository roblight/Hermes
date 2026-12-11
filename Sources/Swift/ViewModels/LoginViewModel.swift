//
//  LoginViewModel.swift
//  Hermes
//
//  Manages authentication state
//

import Foundation
import Combine
import Observation

/// View model for the login screen, managing authentication state and user credentials.
///
/// This view model uses dependency injection to accept a `PandoraProtocol` implementation,
/// enabling test isolation by allowing mock implementations to be injected during testing.
///
/// ## Dependency Injection Pattern
///
/// The view model accepts a `PandoraProtocol` parameter with a default value for production use:
///
/// ```swift
/// // Production usage (uses default AppState.shared.pandora)
/// let viewModel = LoginViewModel()
///
/// // Test usage (inject mock)
/// let mock = MockPandora()
/// let viewModel = LoginViewModel(pandora: mock)
/// ```
///
/// ## Testing
///
/// Use the `testInstance()` helper for convenient test setup:
///
/// ```swift
/// let (viewModel, mock) = LoginViewModel.testInstance()
/// mock.authenticateResult = false
/// mock.authenticateError = SomeError()
/// try await viewModel.authenticate()
/// XCTAssertNotNil(viewModel.errorMessage)
/// ```
///
@MainActor
@Observable
final class LoginViewModel {
    // MARK: - Properties
    
    var username: String = ""
    var password: String = ""
    var isLoading: Bool = false
    var errorMessage: String?
    var credentialAvailabilityMessage: String?
    var credentialPersistenceErrorMessage: String?
    
    @ObservationIgnored
    private let pandora: PandoraProtocol
    @ObservationIgnored
    private let credentialStore: any CredentialStore
    @ObservationIgnored
    private let userDefaults: UserDefaults
    
    /// Whether to persist credentials to UserDefaults/Keychain.
    /// Set to false during testing to prevent test data from polluting real storage.
    @ObservationIgnored
    private let persistCredentials: Bool
    @ObservationIgnored
    var onManualAuthenticationStarted: (@MainActor () -> Void)?
    @ObservationIgnored
    private var pendingManualCredentials: PendingManualCredentials?

    @ObservationIgnored
    var authenticationTimeoutSeconds: TimeInterval = 30
    
    // MARK: - Computed Properties
    
    var isValidEmail: Bool {
        let emailRegex = #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#
        let emailPredicate = NSPredicate(format: "SELF MATCHES[c] %@", emailRegex)
        return emailPredicate.evaluate(with: username)
    }
    
    var canSubmit: Bool {
        !username.isEmpty && !password.isEmpty && isValidEmail && !isLoading
    }

    var showsCredentialRetry: Bool {
        credentialAvailabilityMessage != nil
    }
    
    // MARK: - Initialization
    
    /// Initializes the LoginViewModel with a Pandora implementation
    ///
    /// - Parameters:
    ///   - pandora: The PandoraProtocol implementation to use.
    ///     Defaults to AppState.shared.pandora for production use.
    ///   - persistCredentials: Whether to save credentials to UserDefaults/Keychain.
    ///     Defaults to true for production. Pass false during testing to prevent
    ///     test data from polluting real storage.
    @MainActor
    init(
        pandora: PandoraProtocol? = nil,
        credentialStore: (any CredentialStore)? = nil,
        userDefaults: UserDefaults? = nil,
        persistCredentials: Bool = true
    ) {
        self.pandora = pandora ?? AppState.shared.pandora
        self.credentialStore = credentialStore ?? KeychainManager.shared
        self.userDefaults = userDefaults ?? Self.defaultUserDefaults
        self.persistCredentials = persistCredentials
    }
    
    // MARK: - Public Methods
    
    func authenticate() async throws {
        guard canSubmit else { return }
        onManualAuthenticationStarted?()
        let pendingCredentials = persistCredentials
            ? PendingManualCredentials(username: username, password: password)
            : nil
        try await authenticate(pendingCredentials: pendingCredentials)
    }

    func authenticateRestoredCredentials() async throws {
        guard canSubmit else { return }
        try await authenticate(pendingCredentials: nil)
    }

    /// Starts authentication and waits for Pandora to confirm success, report an
    /// error, or time out, so `isLoading` never sticks. Credentials are only
    /// persisted afterwards, by AppState, via `persistPendingManualCredentials()`.
    private func authenticate(pendingCredentials: PendingManualCredentials?) async throws {
        let submittedUsername = username
        let submittedPassword = password

        isLoading = true
        errorMessage = nil
        credentialPersistenceErrorMessage = nil
        // Stage before starting: Pandora may confirm before `authenticate` returns.
        pendingManualCredentials = pendingCredentials

        do {
            try await waitForAuthentication(username: submittedUsername, password: submittedPassword)
            handleAuthenticationSuccess()
        } catch {
            pendingManualCredentials = nil
            if shouldClearCredentials(after: error) {
                if persistCredentials {
                    await clearPersistedCredentials(username: submittedUsername)
                }
                password = ""
            }
            isLoading = false
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func handleAuthenticationSuccess() {
        isLoading = false
        errorMessage = nil
    }

    func handleAuthenticationError(_ message: String) {
        isLoading = false
        errorMessage = message
    }

    func persistPendingManualCredentials() async {
        guard let credentials = pendingManualCredentials else {
            return
        }
        pendingManualCredentials = nil
        do {
            try await credentialStore.saveCredentials(
                username: credentials.username,
                password: credentials.password
            )
            userDefaults.set(credentials.username, forKey: UserDefaultsKeys.username)
        } catch {
            credentialPersistenceErrorMessage = "Signed in, but Hermes could not save these credentials: \(error.localizedDescription)"
        }
    }

    func discardPendingManualCredentials() {
        pendingManualCredentials = nil
    }

    private func waitForAuthentication(username: String, password: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let waiter = LoginAuthenticationWaiter(continuation: continuation)
            waiter.start(timeout: authenticationTimeoutSeconds) {
                pandora.authenticate(username, password: password, request: nil)
            }
        }
    }

    private func shouldClearCredentials(after error: Error) -> Bool {
        guard case let LoginError.authenticationError(_, code) = error else {
            return false
        }

        // 1001 (invalidAuthToken) also indicates a credential rejection in the context
        // of auth.userLogin — Pandora uses it when the username/password combination
        // is wrong, not just for expired session tokens.
        return code == invalidAuthToken ||
            code == invalidPartnerLogin ||
            code == invalidUsername ||
            code == invalidPassword
    }

    /// Remove the rejected saved credentials so the next launch does not replay them.
    private func clearPersistedCredentials(username: String) async {
        if userDefaults.string(forKey: UserDefaultsKeys.username) == username {
            userDefaults.removeObject(forKey: UserDefaultsKeys.username)
        }
        try? await credentialStore.deleteCredentials(username: username)
    }

    private static var defaultUserDefaults: UserDefaults {
        if isRunningTests {
            return UserDefaults(suiteName: "com.hermes.tests.login.\(UUID().uuidString)")!
        }
        return .standard
    }

    private static var isRunningTests: Bool {
        TestProcessDetection.isRunningTests
    }
    
    // MARK: - Error Types
    
    enum LoginError: LocalizedError {
        case authenticationFailed
        case authenticationTimedOut
        case authenticationError(message: String, code: Int?)

        var errorDescription: String? {
            switch self {
            case .authenticationFailed:
                return "Authentication failed"
            case .authenticationTimedOut:
                return "Timed out while signing in. Please try again."
            case .authenticationError(let message, _):
                return message
            }
        }
    }

    private struct PendingManualCredentials {
        let username: String
        let password: String
    }
}

@MainActor
private final class LoginAuthenticationWaiter {
    private var continuation: CheckedContinuation<Void, Error>?
    private var successObservers: [NSObjectProtocol] = []
    private var errorObservers: [NSObjectProtocol] = []
    private var timeoutTask: Task<Void, Never>?

    init(continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func start(timeout: TimeInterval, authenticate: () -> Bool) {
        for name in [Notification.Name.pandoraDidAuthenticate, Notification.Name("hermes.authenticated")] {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [self] _ in
                Task { @MainActor [self] in
                    self.finish(.success(()))
                }
            }
            successObservers.append(observer)
        }

        for name in [Notification.Name.pandoraDidError, Notification.Name("hermes.error")] {
            let observer = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [self] notification in
                let code = notification.userInfo?["code"] as? Int
                let message = notification.hermesErrorMessage ??
                    code.flatMap(PandoraError.message(for:)) ??
                    "Authentication failed"
                Task { @MainActor [self] in
                    self.finish(.failure(LoginViewModel.LoginError.authenticationError(message: message, code: code)))
                }
            }
            errorObservers.append(observer)
        }

        if timeout > 0 {
            timeoutTask = Task { [self] in
                let nanoseconds = UInt64(timeout * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard !Task.isCancelled else { return }
                self.finish(.failure(LoginViewModel.LoginError.authenticationTimedOut))
            }
        }

        if !authenticate() {
            finish(.failure(LoginViewModel.LoginError.authenticationFailed))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        removeObservers()
        timeoutTask?.cancel()
        timeoutTask = nil

        switch result {
        case .success:
            continuation.resume()
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    private func removeObservers() {
        for observer in successObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        successObservers.removeAll()

        for observer in errorObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        errorObservers.removeAll()
    }
}

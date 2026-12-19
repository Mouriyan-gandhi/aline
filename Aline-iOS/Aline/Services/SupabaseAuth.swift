import Foundation
import Security

/// These are public application configuration, not a backend service/admin credential.
enum SupabaseConfiguration {
    static let projectURL = URL(string: "https://zknhlogjjjeikeugsply.supabase.co")!
    static let publishableKey = "sb_publishable_VmbH3vJwROny0h7LAhilyw_vr9J4m7n"
    /// Enable only after SMTP and six-digit email templates are configured.
    static var emailCodeFlowsEnabled: Bool {
        Bundle.main.object(forInfoDictionaryKey: "ALINE_EMAIL_CODES_READY") as? Bool ?? false
    }
    static var authURL: URL {
        #if ALINE_TESTING
        if let value = ProcessInfo.processInfo.environment["ALINE_TEST_AUTH_URL"], let url = URL(string: value) { return url }
        #endif
        return projectURL.appendingPathComponent("auth/v1")
    }
}

enum SignInError: LocalizedError {
    case notSignedIn, sessionChanged, invalidResponse, storage, providerUnavailable(String), message(String)
    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Please sign in to continue."
        case .sessionChanged: return "The account changed. Please try again."
        case .invalidResponse: return "The sign-in service returned an unexpected response."
        case .storage: return "Your session couldn’t be saved securely on this device."
        case .providerUnavailable(let provider): return "\(provider) sign-in isn’t configured yet. Please use email for now."
        case .message(let value): return value
        }
    }
}

struct AuthUser: Codable, Sendable {
    struct Metadata: Codable, Sendable {
        var fullName: String?
        var name: String?
        var phone: String?
    }
    let id: String
    let email: String?
    let userMetadata: Metadata?
    var displayName: String { userMetadata?.fullName ?? userMetadata?.name ?? "" }
}

struct AuthSession: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval
    let user: AuthUser
}

/// Synchronous Keychain access lets request capture and UI restoration use the same identity.
/// Generation checks prevent an old sign-in/refresh from restoring a logged-out session.
final class AuthSessionStorage: @unchecked Sendable {
    static let shared = AuthSessionStorage()
    private let lock = NSLock()
    private var generationValue = UUID()
    #if ALINE_TESTING
    private var testSession: AuthSession?
    #endif
    private let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.aline.auth.supabase",
        kSecAttrAccount as String: "current-session",
    ]
    var generation: UUID { lock.lock(); defer { lock.unlock() }; return generationValue }
    func read() -> AuthSession? {
        lock.lock(); defer { lock.unlock() }
        #if ALINE_TESTING
        return testSession
        #else
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
        #endif
    }
    func save(_ session: AuthSession, expectedGeneration: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        guard generationValue == expectedGeneration else { throw SignInError.sessionChanged }
        #if ALINE_TESTING
        testSession = session
        #else
        let data = try JSONEncoder().encode(session)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(keychainQuery as CFDictionary, attributes as CFDictionary)
        if updated == errSecItemNotFound {
            let query = keychainQuery.merging(attributes) { _, new in new }
            guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw SignInError.storage }
        } else if updated != errSecSuccess { throw SignInError.storage }
        #endif
    }
    @discardableResult
    func clear(ifGeneration expected: UUID? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let expected, generationValue != expected { return false }
        generationValue = UUID()
        #if ALINE_TESTING
        testSession = nil
        #else
        SecItemDelete(keychainQuery as CFDictionary)
        #endif
        return true
    }
}

actor SupabaseAuth {
    static let shared = SupabaseAuth()
    private var refresh: (generation: UUID, task: Task<AuthSession, Error>)?

    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: TimeInterval?
        let expiresIn: TimeInterval?
        let user: AuthUser
        var session: AuthSession {
            AuthSession(accessToken: accessToken, refreshToken: refreshToken,
                        expiresAt: expiresAt ?? Date().timeIntervalSince1970 + (expiresIn ?? 3600), user: user)
        }
    }
    private struct ServerError: Decodable {
        let msg: String?
        let message: String?
        let errorDescription: String?
        let errorCode: String?
    }
    private func decoder() -> JSONDecoder {
        let value = JSONDecoder(); value.keyDecodingStrategy = .convertFromSnakeCase; return value
    }
    private func request(_ path: String, method: String = "POST", body: [String: Any]? = nil,
                         query: [URLQueryItem] = [], accessToken: String? = nil) async throws -> Data {
        var components = URLComponents(url: SupabaseConfiguration.authURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        if let accessToken { request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SignInError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let error = try? decoder().decode(ServerError.self, from: data)
            if path == "token", accessToken == nil, query.contains(where: { $0.value == "refresh_token" }), [400, 401, 403].contains(http.statusCode) {
                throw SignInError.notSignedIn
            }
            throw SignInError.message(error?.msg ?? error?.message ?? error?.errorDescription ?? "The sign-in request couldn’t finish. Please try again.")
        }
        return data
    }
    private func accept(_ data: Data, generation: UUID) throws -> AuthSession {
        let session = try decoder().decode(TokenResponse.self, from: data).session
        guard UUID(uuidString: session.user.id) != nil, !session.accessToken.isEmpty, !session.refreshToken.isEmpty else { throw SignInError.invalidResponse }
        try AuthSessionStorage.shared.save(session, expectedGeneration: generation)
        return session
    }
    func signUp(email: String, password: String, fullName: String) async throws -> Bool {
        AuthSessionStorage.shared.clear()
        let generation = AuthSessionStorage.shared.generation
        let data = try await request("signup", body: ["email": email, "password": password, "data": ["full_name": fullName]])
        guard generation == AuthSessionStorage.shared.generation else { throw SignInError.sessionChanged }
        if (try? decoder().decode(TokenResponse.self, from: data)) != nil {
            _ = try accept(data, generation: generation)
            return true
        }
        // A confirmation-required signup returns a user without tokens. It grants no session.
        _ = try decoder().decode(AuthUser.self, from: data)
        return false
    }
    func signIn(email: String, password: String) async throws {
        AuthSessionStorage.shared.clear()
        let generation = AuthSessionStorage.shared.generation
        let data = try await request("token", body: ["email": email, "password": password], query: [URLQueryItem(name: "grant_type", value: "password")])
        _ = try accept(data, generation: generation)
    }
    func verify(email: String, code: String, recovery: Bool = false) async throws {
        AuthSessionStorage.shared.clear()
        guard code.count == 6, code.allSatisfy(\.isNumber) else { throw SignInError.message("Enter the 6-digit code from your email.") }
        let generation = AuthSessionStorage.shared.generation
        let data = try await request("verify", body: ["email": email, "token": code, "type": recovery ? "recovery" : "signup"])
        _ = try accept(data, generation: generation)
    }
    func resend(email: String, recovery: Bool = false) async throws {
        if recovery { _ = try await request("recover", body: ["email": email]) }
        else { _ = try await request("resend", body: ["email": email, "type": "signup"]) }
    }
    func recover(email: String) async throws { _ = try await request("recover", body: ["email": email]) }
    func updatePassword(_ password: String) async throws {
        guard password.count >= 6 else { throw SignInError.message("Password must be at least 6 characters.") }
        let token = try await accessToken()
        _ = try await request("user", method: "PUT", body: ["password": password], accessToken: token)
    }
    func accessToken(expectedUserID: String? = nil) async throws -> String {
        guard let original = AuthSessionStorage.shared.read() else { throw SignInError.notSignedIn }
        if let expectedUserID, expectedUserID != original.user.id { throw SignInError.sessionChanged }
        let generation = AuthSessionStorage.shared.generation
        if original.expiresAt > Date().timeIntervalSince1970 + 60 { return original.accessToken }
        let task: Task<AuthSession, Error>
        if let existing = refresh, existing.generation == generation { task = existing.task }
        else {
            task = Task {
                let data = try await self.request("token", body: ["refresh_token": original.refreshToken], query: [URLQueryItem(name: "grant_type", value: "refresh_token")])
                return try self.accept(data, generation: generation)
            }
            refresh = (generation, task)
        }
        do {
            let updated = try await task.value
            if refresh?.generation == generation { refresh = nil }
            guard generation == AuthSessionStorage.shared.generation, updated.user.id == original.user.id else { throw SignInError.sessionChanged }
            return updated.accessToken
        } catch {
            if refresh?.generation == generation { refresh = nil }
            if case SignInError.notSignedIn = error, generation == AuthSessionStorage.shared.generation {
                AuthSessionStorage.shared.clear(ifGeneration: generation)
                await MainActor.run { NotificationCenter.default.post(name: .authSessionDidExpire, object: nil) }
            }
            throw error
        }
    }
    func revoke(_ accessToken: String) async {
        _ = try? await request("logout", query: [URLQueryItem(name: "scope", value: "local")], accessToken: accessToken)
    }
}

extension Notification.Name {
    static let authSessionDidExpire = Notification.Name("AlineAuthSessionDidExpire")
}

extension SupabaseAuth {
    func providerEnabled(_ provider: String) async throws -> Bool {
        let data = try await request("settings", method: "GET")
        let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (settings?["external"] as? [String: Any])?[provider] as? Bool == true
    }
    func exchange(code: String, verifier: String, generation: UUID) async throws {
        let data = try await request("token", body: ["auth_code": code, "code_verifier": verifier], query: [URLQueryItem(name: "grant_type", value: "pkce")])
        _ = try accept(data, generation: generation)
    }
}

#if canImport(UIKit)
import UIKit
import AuthenticationServices
import CryptoKit

/// Uses Supabase's OAuth redirect and a PKCE verifier, never a Google account webpage dismissal.
@MainActor
final class AlineGoogleSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = AlineGoogleSignIn()
    private var browser: ASWebAuthenticationSession?
    private weak var anchor: UIWindow?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor ?? ASPresentationAnchor() }

    func signIn() async throws {
        guard browser == nil else { throw SignInError.message("A sign-in request is already open.") }
        guard try await SupabaseAuth.shared.providerEnabled("google") else { throw SignInError.providerUnavailable("Google") }
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else {
            throw SignInError.message("Please reopen the sign-in screen and try again.")
        }
        anchor = window
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw SignInError.invalidResponse }
        func base64URL(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let verifier = base64URL(Data(random))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        AuthSessionStorage.shared.clear()
        let generation = AuthSessionStorage.shared.generation
        var url = URLComponents(url: SupabaseConfiguration.authURL.appendingPathComponent("authorize"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "provider", value: "google"), URLQueryItem(name: "redirect_to", value: "alineapp-auth://auth-callback"), URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "s256")]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let browser = ASWebAuthenticationSession(url: url.url!, callbackURLScheme: "alineapp-auth") { callback, error in
                Task { @MainActor in
                    self.browser = nil
                    if let error { continuation.resume(throwing: error); return }
                    guard let callback, callback.scheme == "alineapp-auth", callback.host == "auth-callback",
                          let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
                        continuation.resume(throwing: SignInError.invalidResponse); return
                    }
                    if let message = parts.queryItems?.first(where: { $0.name == "error_description" })?.value {
                        continuation.resume(throwing: SignInError.message(message)); return
                    }
                    guard let code = parts.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                        continuation.resume(throwing: SignInError.invalidResponse); return
                    }
                    do {
                        try await SupabaseAuth.shared.exchange(code: code, verifier: verifier, generation: generation)
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = false
            self.browser = browser
            if !browser.start() { self.browser = nil; continuation.resume(throwing: SignInError.message("The Google sign-in window couldn’t open.")) }
        }
    }
}
#endif

extension SupabaseAuth {
    func signInWithApple(identityToken: String, nonce: String, fullName: String?, generation: UUID) async throws {
        let data = try await request("token", body: ["provider": "apple", "id_token": identityToken, "nonce": nonce], query: [URLQueryItem(name: "grant_type", value: "id_token")])
        let session = try accept(data, generation: generation)
        if let fullName, !fullName.isEmpty, generation == AuthSessionStorage.shared.generation {
            // Apple supplies the name only on initial authorization. Keep the actual
            // credential name locally even if the best-effort metadata update is offline.
            let user = AuthUser(id: session.user.id, email: session.user.email,
                                userMetadata: AuthUser.Metadata(fullName: fullName, name: session.user.userMetadata?.name, phone: session.user.userMetadata?.phone))
            try AuthSessionStorage.shared.save(AuthSession(accessToken: session.accessToken, refreshToken: session.refreshToken, expiresAt: session.expiresAt, user: user), expectedGeneration: generation)
            _ = try? await request("user", method: "PUT", body: ["data": ["full_name": fullName]], accessToken: session.accessToken)
        }
    }
}

#if canImport(UIKit)
@MainActor
final class AlineAppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    static let shared = AlineAppleSignIn()
    private var pending: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?
    private var controller: ASAuthorizationController?
    private var window: UIWindow?

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window! }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else { finish(.failure(SignInError.invalidResponse)); return }
        finish(.success(credential))
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<ASAuthorizationAppleIDCredential, Error>) {
        let continuation = pending
        pending = nil; controller = nil
        continuation?.resume(with: result)
    }
    func signIn() async throws {
        guard pending == nil else { throw SignInError.message("A sign-in request is already open.") }
        guard try await SupabaseAuth.shared.providerEnabled("apple") else { throw SignInError.providerUnavailable("Apple") }
        guard let anchor = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { throw SignInError.message("Please reopen the sign-in screen and try again.") }
        window = anchor
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw SignInError.invalidResponse }
        let nonce = Data(bytes).base64EncodedString()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        AuthSessionStorage.shared.clear()
        let generation = AuthSessionStorage.shared.generation
        let credential = try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            let authorization = ASAuthorizationController(authorizationRequests: [request])
            authorization.delegate = self
            authorization.presentationContextProvider = self
            controller = authorization
            authorization.performRequests()
        }
        guard let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { throw SignInError.invalidResponse }
        let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }
        try await SupabaseAuth.shared.signInWithApple(identityToken: token, nonce: nonce, fullName: name, generation: generation)
    }
}
#endif

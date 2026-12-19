import Foundation

/// Legacy wire field name. Real requests use the Keychain session's account UUID;
/// TaskLocal capture keeps queued work bound to its starting account. The backend derives
/// ownership independently from the verified bearer token. Legacy IDs remain for fixtures.
enum DeviceIdentity {
    private static let deviceIDKey = "communityDeviceID"

    static let identityContext = TaskLocal<String?>(wrappedValue: nil)

    static var deviceID: String {
        if let scoped = identityContext.get() { return scoped }
        if let account = AuthSessionStorage.shared.read()?.user.id { return account }
        if let existing = UserDefaults.standard.string(forKey: deviceIDKey) {
            return existing
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: deviceIDKey)
        return fresh
    }

    /// A deleted account starts over as a brand-new identity on next use.
    static func reset() {
        UserDefaults.standard.removeObject(forKey: deviceIDKey)
    }
}

enum APIError: LocalizedError {
    case badStatus(Int)
    case badURL
    var errorDescription: String? {
        switch self {
        case .badStatus(let status): return "Backend HTTP status \(status)"
        case .badURL: return "Set ALINE_API_BASE_URL to a valid HTTP or HTTPS backend URL."
        }
    }
}

/// Thin JSON-over-HTTP client for the Aline backend. Snake_case on the wire, camelCase in
/// Swift, converted by the shared coders — DTOs never spell out CodingKeys.
enum APIClient {
    /// Defaults to the local development backend. Override with the `ALINE_API_BASE_URL` environment
    /// variable (Xcode scheme → Run → Arguments) to point a debug build at a local backend.
    static let baseURL: URL? = {
        if let override = ProcessInfo.processInfo.environment["ALINE_API_BASE_URL"] {
            guard let url = URL(string: override), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
            return url
        }
        // Bundle configuration also works when an installed iPhone app launches
        // without Xcode's scheme environment variables.
        if let value = Bundle.main.object(forInfoDictionaryKey: "ALINE_API_BASE_URL") as? String,
           let url = URL(string: value), url.scheme == "https", url.host != nil {
            return url
        }
        #if DEBUG
        return URL(string: "http://127.0.0.1:8000")
        #else
        guard let value = Bundle.main.object(forInfoDictionaryKey: "ALINE_API_BASE_URL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
        #endif
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    static func url(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let baseURL, var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw APIError.badURL
        }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%?#"))
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map { segment in
            String(segment).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(segment)
        }
        components.percentEncodedPath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/").map(String.init).reduce("") { $0 + "/" + $1 } + "/" + segments.joined(separator: "/")
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else { throw APIError.badURL }
        return url
    }

    /// `device_id` plus any extra items — nearly every endpoint is scoped to the device.
    static func deviceQuery(_ extra: [URLQueryItem] = []) -> [URLQueryItem] {
        [URLQueryItem(name: "device_id", value: DeviceIdentity.deviceID)] + extra
    }

    static func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 60) async throws -> T {
        try await send(path, method: "GET", query: query, body: Optional<Int>.none, timeout: timeout)
    }

    static func post<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try await send(path, method: "POST", query: query, body: Optional<Int>.none)
    }

    static func send<T: Decodable, Body: Encodable>(
        _ path: String, method: String, query: [URLQueryItem] = [], body: Body?, timeout: TimeInterval = 60
    ) async throws -> T {
        let data = try await raw(path, method: method, query: query, body: body, timeout: timeout)
        return try decoder.decode(T.self, from: data)
    }

    @discardableResult
    static func raw<Body: Encodable>(
        _ path: String, method: String, query: [URLQueryItem] = [], body: Body?, timeout: TimeInterval = 60
    ) async throws -> Data {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        #if ALINE_TESTING
        let insecureTest = ProcessInfo.processInfo.environment["ALINE_TESTING_INSECURE_BACKEND"] == "1"
        #else
        let insecureTest = false
        #endif
        let authGeneration = AuthSessionStorage.shared.generation
        if !insecureTest {
            let token = try await SupabaseAuth.shared.accessToken(expectedUserID: DeviceIdentity.identityContext.get() ?? AuthSessionStorage.shared.read()?.user.id)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badStatus(-1) }
        if http.statusCode == 401, !insecureTest, AuthSessionStorage.shared.clear(ifGeneration: authGeneration) {
            await MainActor.run { NotificationCenter.default.post(name: .authSessionDidExpire, object: nil) }
        }
        guard (200...299).contains(http.statusCode) else { throw APIError.badStatus(http.statusCode) }
        return data
    }

    static func delete(_ path: String, query: [URLQueryItem] = []) async throws {
        try await raw(path, method: "DELETE", query: query, body: Optional<Int>.none)
    }
}

/// For endpoints whose response body carries nothing the app needs.
struct EmptyResponse: Decodable {}


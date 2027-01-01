import Foundation

final class SignedInAvailabilityClient {
    static let shared = SignedInAvailabilityClient()

    private let session: URLSession
    private(set) var lastTokenSource: TokenSource = .none
    private(set) var lastDiagnostic: AvailabilityDiagnostic?

    func clearCachedSession() {
        lastTokenSource = .none
        lastDiagnostic = nil
    }

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = CheckTimeouts.networkRequest
            configuration.timeoutIntervalForResource = CheckTimeouts.networkResource
            configuration.httpCookieStorage = HTTPCookieStorage.shared
            configuration.httpShouldSetCookies = true
            self.session = URLSession(configuration: configuration)
        }
    }

    func fetch(passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [DayAvailability] {
        do {
            return try await fetchOnce(passes: passes, startDate: startDate, endDate: endDate, bearerOverride: nil)
        } catch {
            // If the signed-in cookie token was rejected, retry once with a fresh client token.
            guard AvailabilityCheckError.isAuthenticationFailure(error),
                  Self.sessionCookieToken() != nil,
                  let clientToken = await freshClientToken() else {
                throw error
            }
            return try await fetchOnce(passes: passes, startDate: startDate, endDate: endDate, bearerOverride: clientToken)
        }
    }

    private func fetchOnce(passes: [MagicKeyPass], startDate: String, endDate: String, bearerOverride: String?) async throws -> [DayAvailability] {
        do {
            return try await postV3(passes: passes, startDate: startDate, endDate: endDate, bearerOverride: bearerOverride)
        } catch {
            do {
                return try await getV2(passes: passes, startDate: startDate, endDate: endDate, bearerOverride: bearerOverride)
            } catch {
                throw AvailabilityCheckError.wrap(error, endpoint: "availability v2")
            }
        }
    }

    private func postV3(passes: [MagicKeyPass], startDate: String, endDate: String, bearerOverride: String?) async throws -> [DayAvailability] {
        guard let url = URL(string: DisneyURLs.availabilityV3) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en_US", forHTTPHeaderField: "accept-language")
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(DisneyURLs.selectParty.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: AvailabilityRequestFactory.v3Payload(passes: passes, startDate: startDate, endDate: endDate))
        if let token = await bearer(override: bearerOverride) {
            request.setValue("BEARER \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(String(token.suffix(20)) + "Tmkc", forHTTPHeaderField: "x-conversation-id")
        }
        request.timeoutInterval = CheckTimeouts.networkRequest
        let (data, response) = try await data(for: request, endpoint: "availability v3")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        lastDiagnostic = AvailabilityDiagnostic(
            endpoint: "availability v3 via URLSession",
            status: status,
            tokenSource: lastTokenSource,
            date: startDate,
            path: "/availability/api/v3/availabilities",
            errorName: "",
            responseBytes: data.count,
            origin: "URLSession"
        )
        try Self.validate(response: response, data: data, endpoint: "availability v3")
        return try AvailabilityParser.parse(data: data)
    }

    private func getV2(passes: [MagicKeyPass], startDate: String, endDate: String, bearerOverride: String?) async throws -> [DayAvailability] {
        let query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: startDate, endDate: endDate)
        guard let url = URL(string: DisneyURLs.availabilityV2 + "?" + query) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en_US", forHTTPHeaderField: "accept-language")
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(DisneyURLs.selectParty.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let token = await bearer(override: bearerOverride) {
            request.setValue("BEARER \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(String(token.suffix(20)) + "Tmkc", forHTTPHeaderField: "x-conversation-id")
        }
        request.timeoutInterval = CheckTimeouts.networkRequest
        let (data, response) = try await data(for: request, endpoint: "availability v2")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        lastDiagnostic = AvailabilityDiagnostic(
            endpoint: "availability v2 via URLSession",
            status: status,
            tokenSource: lastTokenSource,
            date: startDate,
            path: "/availability/api/v2/availabilities/",
            errorName: "",
            responseBytes: data.count,
            origin: "URLSession"
        )
        try Self.validate(response: response, data: data, endpoint: "availability v2")
        return try AvailabilityParser.parse(data: data)
    }

    private func data(for request: URLRequest, endpoint: String) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw AvailabilityCheckError.wrap(error, endpoint: endpoint)
        }
    }

    private func bearer(override: String?) async -> String? {
        if let override, !override.isEmpty {
            lastTokenSource = .override
            return override
        }
        return await authorizationToken()
    }

    private func authorizationToken() async -> String? {
        if let cookieToken = Self.sessionCookieToken() {
            lastTokenSource = .sessionCookie
            return cookieToken
        }
        let token = try? await clientToken()
        lastTokenSource = token == nil ? .none : .clientToken
        return token
    }

    /// Disney's availability service accepts the anonymous client token issued by
    /// `GET /profile-api/authentication/get-client-token/`. A stale signed-in cookie
    /// token can be rejected with HTTP 401/403, so callers retry with this token.
    func freshClientToken() async -> String? {
        try? await clientToken()
    }

    /// Reads the signed-in Disney cookie copied from WKWebView. Never log this value.
    static func sessionCookieToken() -> String? {
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        if let jwt = cookies.first(where: { $0.name == "pep_jwt_token" && $0.domain.contains("disney") && !$0.value.isEmpty })?.value,
           let access = accessToken(fromPepJWT: jwt) {
            return access
        }
        let names = ["pep_oauth_token", "AUTH_TOKEN", "access_token"]
        for name in names {
            if let cookie = cookies.first(where: { $0.name == name && $0.domain.contains("disney") && !$0.value.isEmpty }) {
                return cookie.value
            }
        }
        return nil
    }

    /// Reads the Disney access token out of the pep_jwt_token cookie. Never log the result.
    static func accessToken(fromPepJWT jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload.append("=") }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let disney = json["disney"] as? [String: Any],
              let token = disney["token"] as? [String: Any],
              let access = token["access_token"] as? String,
              !access.isEmpty else {
            return nil
        }
        return access
    }

    private func clientToken() async throws -> String {
        guard let url = URL(string: DisneyURLs.clientToken) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        // Disney answers POST on get-client-token with HTTP 405 (Method not allowed).
        // GET returns the client token that the availability API accepts.
        request.httpMethod = "GET"
        request.timeoutInterval = CheckTimeouts.networkRequest
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(DisneyURLs.selectParty.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await data(for: request, endpoint: "client token")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw AvailabilityCheckError.authenticationRequired(endpoint: "client token", status: status)
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let token = json?["access_token"] as? String, !token.isEmpty else {
            throw AvailabilityCheckError(
                message: "Verified Pass Availability could not get a Disney client token (HTTP \(status) from get-client-token).",
                authenticationFailure: status == 401 || status == 403 || status == 0
            )
        }
        return token
    }

    private static func validate(response: URLResponse, data: Data, endpoint: String) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw AvailabilityCheckError.authenticationRequired(endpoint: endpoint, status: status)
        }
        guard (200..<300).contains(status) else {
            throw AvailabilityCheckError(
                message: "Verified Pass Availability failed: HTTP \(status) from \(endpoint).",
                authenticationFailure: false
            )
        }
        if let text = String(data: data, encoding: .utf8), text.contains("<HTML") {
            throw AvailabilityCheckError(
                message: "Verified Pass Availability failed: \(endpoint) returned a login page instead of availability (HTTP \(status)).",
                authenticationFailure: true
            )
        }
    }

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}

final class PublicCalendarClient {
    static let shared = PublicCalendarClient()

    private var memoryCache: [String: [DayAvailability]] = [:]
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = CheckTimeouts.networkRequest
            configuration.timeoutIntervalForResource = CheckTimeouts.networkResource
            self.session = URLSession(configuration: configuration)
        }
    }

    func cached(productType: String) -> [DayAvailability]? {
        memoryCache[productType]
    }

    func clearMemoryCache() {
        memoryCache.removeAll()
    }

    func store(_ days: [DayAvailability], productType: String) {
        memoryCache[productType] = days
    }

    func fetch(productType: String, months: Int = 4, force: Bool = false) async throws -> [DayAvailability] {
        if !force, let cached = memoryCache[productType], !cached.isEmpty {
            return cached
        }
        var components = URLComponents(string: DisneyURLs.publicCalendarBase)!
        components.queryItems = [
            URLQueryItem(name: "product-types", value: productType),
            URLQueryItem(name: "destinationId", value: "DLR"),
            URLQueryItem(name: "numMonths", value: String(months))
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = CheckTimeouts.networkRequest
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(SignedInAvailabilityClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        let days = try AvailabilityParser.parsePublicCalendar(data: data)
        memoryCache[productType] = days
        return days
    }
}

final class CompanionWatcherClient {
    func ping(baseURL: URL) async -> String? {
        var request = URLRequest(url: baseURL)
        request.timeoutInterval = 8
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<500).contains(status) ? "Reachable (\(status))" : "Unexpected status \(status)"
        } catch {
            return error.localizedDescription
        }
    }
}

struct AvailabilityCheckError: LocalizedError, Equatable {
    var message: String
    var authenticationFailure: Bool

    var errorDescription: String? { message }

    static func authenticationRequired(endpoint: String, status: Int) -> AvailabilityCheckError {
        AvailabilityCheckError(
            message: "Verified Pass Availability failed: HTTP \(status) from \(endpoint) (authentication required, NSURLError -1013). The Disney availability API rejected the request even though the party page was not showing a login form.",
            authenticationFailure: true
        )
    }

    static func wrap(_ error: Error, endpoint: String) -> Error {
        if let known = error as? AvailabilityCheckError { return known }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == URLError.userAuthenticationRequired.rawValue {
            return authenticationRequired(endpoint: endpoint, status: 401)
        }
        if let urlError = error as? URLError, urlError.code == .userAuthenticationRequired {
            return authenticationRequired(endpoint: endpoint, status: 401)
        }
        return AvailabilityCheckError(
            message: "Verified Pass Availability failed on \(endpoint): \(error.localizedDescription)",
            authenticationFailure: false
        )
    }

    static func describe(_ error: Error) -> String {
        if let known = error as? AvailabilityCheckError { return known.message }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == URLError.userAuthenticationRequired.rawValue {
            return authenticationRequired(endpoint: "signed-in availability", status: 401).message
        }
        return error.localizedDescription
    }

    static func isAuthenticationFailure(_ error: Error) -> Bool {
        if let known = error as? AvailabilityCheckError { return known.authenticationFailure }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == URLError.userAuthenticationRequired.rawValue
    }
}

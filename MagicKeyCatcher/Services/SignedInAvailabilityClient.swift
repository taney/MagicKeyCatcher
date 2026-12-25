import Foundation

final class SignedInAvailabilityClient {
    static let shared = SignedInAvailabilityClient()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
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
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(DisneyURLs.selectParty.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: AvailabilityRequestFactory.v3Payload(passes: passes, startDate: startDate, endDate: endDate))
        if let token = await bearer(override: bearerOverride) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await data(for: request, endpoint: "availability v3")
        try Self.validate(response: response, data: data, endpoint: "availability v3")
        return try AvailabilityParser.parse(data: data)
    }

    private func getV2(passes: [MagicKeyPass], startDate: String, endDate: String, bearerOverride: String?) async throws -> [DayAvailability] {
        let query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: startDate, endDate: endDate)
        guard let url = URL(string: DisneyURLs.availabilityV2 + "?" + query) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let token = await bearer(override: bearerOverride) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await data(for: request, endpoint: "availability v2")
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
        if let override, !override.isEmpty { return override }
        return await authorizationToken()
    }

    private func authorizationToken() async -> String? {
        if let cookieToken = Self.sessionCookieToken() {
            return cookieToken
        }
        return try? await clientToken()
    }

    /// Disney's availability service accepts the anonymous client token issued by
    /// `GET /profile-api/authentication/get-client-token/`. A stale signed-in cookie
    /// token can be rejected with HTTP 401/403, so callers retry with this token.
    func freshClientToken() async -> String? {
        try? await clientToken()
    }

    /// Reads the signed-in Disney cookie copied from WKWebView. Never log this value.
    static func sessionCookieToken() -> String? {
        let names = ["pep_oauth_token", "AUTH_TOKEN", "access_token"]
        let cookies = HTTPCookieStorage.shared.cookies ?? []
        for name in names {
            if let cookie = cookies.first(where: { $0.name == name && $0.domain.contains("disney") && !$0.value.isEmpty }) {
                return cookie.value
            }
        }
        return nil
    }

    private func clientToken() async throws -> String {
        guard let url = URL(string: DisneyURLs.clientToken) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        // Disney answers POST on get-client-token with HTTP 405 (Method not allowed).
        // GET returns the client token that the availability API accepts.
        request.httpMethod = "GET"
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

    func fetch(productType: String, months: Int = 4) async throws -> [DayAvailability] {
        var components = URLComponents(string: DisneyURLs.publicCalendarBase)!
        components.queryItems = [
            URLQueryItem(name: "product-types", value: productType),
            URLQueryItem(name: "destinationId", value: "DLR"),
            URLQueryItem(name: "numMonths", value: String(months))
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(SignedInAvailabilityClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return try AvailabilityParser.parsePublicCalendar(data: data)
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

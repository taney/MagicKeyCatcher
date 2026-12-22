import Foundation

final class SignedInAvailabilityClient {
    static let shared = SignedInAvailabilityClient()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [DayAvailability] {
        do {
            return try await postV3(passes: passes, startDate: startDate, endDate: endDate)
        } catch {
            return try await getV2(passes: passes, startDate: startDate, endDate: endDate)
        }
    }

    private func postV3(passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [DayAvailability] {
        guard let url = URL(string: DisneyURLs.availabilityV3) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(DisneyURLs.selectParty.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: AvailabilityRequestFactory.v3Payload(passes: passes, startDate: startDate, endDate: endDate))
        if let token = try? await clientToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        try Self.validate(response: response, data: data)
        return try AvailabilityParser.parse(data: data)
    }

    private func getV2(passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [DayAvailability] {
        let query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: startDate, endDate: endDate)
        guard let url = URL(string: DisneyURLs.availabilityV2 + "?" + query) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(DisneyURLs.origin, forHTTPHeaderField: "Origin")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let token = try? await clientToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        try Self.validate(response: response, data: data)
        return try AvailabilityParser.parse(data: data)
    }

    private func clientToken() async throws -> String {
        guard let url = URL(string: DisneyURLs.clientToken) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let token = json?["access_token"] as? String, !token.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        return token
    }

    private static func validate(response: URLResponse, data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw URLError(.userAuthenticationRequired)
        }
        guard (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        if let text = String(data: data, encoding: .utf8), text.contains("<HTML") {
            throw URLError(.cannotParseResponse)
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

import Foundation

public enum OutageAPIError: Error, LocalizedError, Sendable {
    case http(Int)
    case notJSON(String?)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .http(let code): tr("Сервер відповів кодом \(code)", "Server responded with code \(code)")
        case .notJSON(let type): tr("Сервер повернув не JSON (\(type ?? "невідомий тип")). Можлива перевірка Cloudflare.",
                                    "Server returned non-JSON (\(type ?? "unknown type")). Possibly a Cloudflare check.")
        case .decoding(let message): tr("Не вдалося розібрати відповідь: \(message)", "Could not parse the response: \(message)")
        }
    }
}

/// The client of the unofficial off.energy.mk.ua API.
public struct OutageAPI: Sendable {
    public static let defaultBaseURL = URL(string: "https://off.energy.mk.ua/api/")!

    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL = OutageAPI.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("OutageWidgets/0.1 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            guard (200..<300).contains(http.statusCode) else { throw OutageAPIError.http(http.statusCode) }
            let contentType = http.value(forHTTPHeaderField: "Content-Type")
            guard contentType?.contains("json") == true else { throw OutageAPIError.notJSON(contentType) }
        }
        do {
            return try APIDate.decoder.decode(T.self, from: data)
        } catch {
            throw OutageAPIError.decoding(String(describing: error))
        }
    }

    // MARK: Schedules

    public func activeSchedules() async throws -> [ScheduleDayDTO] { try await get("v2/schedule/active") }
    public func timeSeries() async throws -> [TimeSlotDTO] { try await get("schedule/time-series") }
    public func queues(kind: QueueKind) async throws -> [OutageQueue] { try await get("outage-queue/by-type/\(kind.rawValue)") }

    /// All data for the widget in one snapshot.
    public func fetchSnapshot(now: Date = .now) async throws -> Snapshot {
        async let days = activeSchedules()
        async let slots = timeSeries()
        async let gav = queues(kind: .gav)
        async let sgav = queues(kind: .sgav)
        async let gpv = queues(kind: .gpv)
        let normalized = ScheduleNormalizer.normalize(try await days, timeSlots: try await slots)
        return Snapshot(fetchedAt: now, queues: try await gpv + gav + sgav, days: normalized)
    }

    // MARK: Addresses

    public func filii() async throws -> [Filiya] { try await get("addr/filii") }
    public func settlements(filiya: Int) async throws -> [Settlement] { try await get("addr/filii/\(filiya)/ns") }
    public func streets(settlement: Int) async throws -> [Street] { try await get("addr/ns/\(settlement)/street") }
    public func houses(street: Int) async throws -> [House] { try await get("addr/street/\(street)/dom") }
    public func queues(house: Int) async throws -> [AddressQueueDTO] { try await get("addr/dom/\(house)/outage-queue") }
}

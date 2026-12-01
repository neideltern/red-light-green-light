import Foundation

/// Queue type. The values are the same as `type_id` in the API.
public enum QueueKind: Int, Codable, Sendable, CaseIterable {
    case gav = 1   // emergency outage schedule (GAV)
    case sgav = 2  // special emergency outage schedule (SGAV)
    case gpv = 3   // hourly outage schedule (GPV)

    public var title: String {
        switch self {
        case .gav: tr("ГАВ", "GAV")
        case .sgav: tr("СГАВ", "SGAV")
        case .gpv: tr("ГПВ", "Group")
        }
    }
}

/// A queue from `/api/outage-queue/by-type/{1,2,3}`.
public struct OutageQueue: Codable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let typeId: Int
    /// `true`: the queue has no power now (current outage).
    public let enabled: Bool
    public let deleted: Bool

    public init(id: Int, name: String, typeId: Int, enabled: Bool = false, deleted: Bool = false) {
        self.id = id
        self.name = name
        self.typeId = typeId
        self.enabled = enabled
        self.deleted = deleted
    }

    public var kind: QueueKind? { QueueKind(rawValue: typeId) }

    /// "ГПВ 3.1"
    public var displayName: String { "\(kind?.title ?? tr("Черга", "Queue")) \(name)" }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, deleted
        case typeId = "type_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        typeId = try c.decode(Int.self, forKey: .typeId)
        enabled = c.decodeFlexibleBool(forKey: .enabled)
        deleted = c.decodeFlexibleBool(forKey: .deleted)
    }
}

/// A slot from `/api/schedule/time-series`.
public struct TimeSlotDTO: Codable, Hashable, Sendable {
    public let id: Int
    public let start: String
    public let end: String

    /// Slot number 0..47 from the start time ("07:30:00" → 15).
    public var slotIndex: Int? {
        let parts = start.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let index = parts[0] * 2 + parts[1] / 30
        return (0..<Kyiv.slotsPerDay).contains(index) ? index : nil
    }
}

/// A schedule cell: queue × slot × type.
public struct SeriesCellDTO: Codable, Hashable, Sendable {
    public let timeSeriesId: Int
    public let outageQueueId: Int
    public let type: String

    enum CodingKeys: String, CodingKey {
        case type
        case timeSeriesId = "time_series_id"
        case outageQueueId = "outage_queue_id"
    }
}

/// A day from `/api/v2/schedule/active`.
public struct ScheduleDayDTO: Codable, Hashable, Sendable {
    public let id: Int
    public let from: Date
    public let to: Date
    public let series: [SeriesCellDTO]?
}

// MARK: - Address directory

public struct Filiya: Codable, Hashable, Sendable, Identifiable {
    public let idfilial: Int
    public let fullname: String
    public var id: Int { idfilial }
}

public struct Settlement: Codable, Hashable, Sendable, Identifiable {
    public let idnaspunkt: Int
    public let naznaspunkt: String
    public var id: Int { idnaspunkt }
}

public struct Street: Codable, Hashable, Sendable, Identifiable {
    public let idstreet: Int
    public let nazstreet: String
    public var id: Int { idstreet }
}

public struct House: Codable, Hashable, Sendable, Identifiable {
    public let iddom: Int
    public let nazdom: String
    public var id: Int { iddom }
}

/// An item from `/api/addr/dom/{iddom}/outage-queue`.
public struct AddressQueueDTO: Codable, Hashable, Sendable {
    public struct OutageType: Codable, Hashable, Sendable {
        public let id: Int
        public let name: String
    }

    public let outage: OutageQueue
    public let outageType: OutageType
}

// MARK: - Helpers

extension KeyedDecodingContainer {
    /// A string, also if the API gives a number.
    func decodeFlexibleString(forKey key: Key) -> String? {
        if let v = try? decode(String.self, forKey: key) { return v }
        if let v = try? decode(Int.self, forKey: key) { return String(v) }
        return nil
    }

    /// The API gives 0/1. If this changes, we also accept Bool and a string.
    func decodeFlexibleBool(forKey key: Key) -> Bool {
        if let v = try? decode(Bool.self, forKey: key) { return v }
        if let v = try? decode(Int.self, forKey: key) { return v != 0 }
        if let v = try? decode(String.self, forKey: key) { return v == "1" || v.lowercased() == "true" }
        return false
    }
}

enum APIDate {
    private static let formats = [
        "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        "yyyy-MM-dd HH:mm:ss",
    ]

    static func parse(_ string: String) -> Date? {
        for format in formats {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = format
            if let d = f.date(from: string) { return d }
        }
        return nil
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = parse(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unknown date format: \(s)")
            }
            return date
        }
        return d
    }()
}

import Foundation

// Lenient decoding for an undocumented endpoint: every field is optional, wrong
// types become nil, and one malformed array entry never sinks the rest.

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    func lenientDate(_ key: Key) -> Date? {
        if let number = lenient(Double.self, key) { return Timestamp.fromEpoch(number) }
        if let string = lenient(String.self, key) { return Timestamp.parse(string) }
        return nil
    }

    func lossyArray<T: Decodable>(_ type: T.Type, _ key: Key) -> [T]? {
        lenient([Lossy<T>].self, key)?.compactMap(\.value)
    }
}

struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) {
        value = try? T(from: decoder)
    }
}

public enum Timestamp {
    public static func parse(_ string: String) -> Date? {
        if let number = Double(string) { return fromEpoch(number) }
        // ISO8601DateFormatter isn't Sendable, so build both per call.
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    /// Values above 1e12 are epoch milliseconds, anything else is seconds.
    public static func fromEpoch(_ value: Double) -> Date {
        Date(timeIntervalSince1970: value > 1e12 ? value / 1000 : value)
    }
}

public struct UsageWindow: Equatable, Sendable, Decodable {
    public var utilization: Double?
    public var resetsAt: Date?

    enum CodingKeys: String, CodingKey {
        case utilization
        case resetsAt = "resets_at"
    }

    public init(utilization: Double? = nil, resetsAt: Date? = nil) {
        self.utilization = utilization
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        utilization = c.lenient(Double.self, .utilization)
        resetsAt = c.lenientDate(.resetsAt)
    }
}

public struct UsageLimit: Equatable, Sendable, Decodable {
    public var kind: String?
    public var group: String?
    public var severity: String?
    public var percent: Double?
    public var resetsAt: Date?

    enum CodingKeys: String, CodingKey {
        case kind, group, severity, percent
        case resetsAt = "resets_at"
    }

    public init(kind: String? = nil, group: String? = nil, severity: String? = nil, percent: Double? = nil, resetsAt: Date? = nil) {
        self.kind = kind
        self.group = group
        self.severity = severity
        self.percent = percent
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.lenient(String.self, .kind)
        group = c.lenient(String.self, .group)
        severity = c.lenient(String.self, .severity)
        percent = c.lenient(Double.self, .percent)
        resetsAt = c.lenientDate(.resetsAt)
    }
}

public struct Money: Equatable, Sendable, Decodable {
    public var amountMinor: Int?
    public var currency: String?
    public var exponent: Int?

    enum CodingKeys: String, CodingKey {
        case amountMinor = "amount_minor"
        case currency, exponent
    }

    public init(amountMinor: Int? = nil, currency: String? = nil, exponent: Int? = nil) {
        self.amountMinor = amountMinor
        self.currency = currency
        self.exponent = exponent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amountMinor = c.lenient(Int.self, .amountMinor)
        currency = c.lenient(String.self, .currency)
        exponent = c.lenient(Int.self, .exponent)
    }
}

public struct Spend: Equatable, Sendable, Decodable {
    public var used: Money?
    public var limit: Money?
    public var percent: Double?
    public var severity: String?
    public var enabled: Bool?
    public var resetsAt: Date?

    enum CodingKeys: String, CodingKey {
        case used, limit, percent, severity, enabled
        case resetsAt = "resets_at"
    }

    public init(used: Money? = nil, limit: Money? = nil, percent: Double? = nil, severity: String? = nil, enabled: Bool? = nil, resetsAt: Date? = nil) {
        self.used = used
        self.limit = limit
        self.percent = percent
        self.severity = severity
        self.enabled = enabled
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = c.lenient(Money.self, .used)
        limit = c.lenient(Money.self, .limit)
        percent = c.lenient(Double.self, .percent)
        severity = c.lenient(String.self, .severity)
        enabled = c.lenient(Bool.self, .enabled)
        resetsAt = c.lenientDate(.resetsAt)
    }
}

public struct BreakdownRow: Equatable, Sendable, Decodable {
    public var key: String?
    public var displayName: String?
    public var percent: Double?
    public var percentOfLimit: Double?

    enum CodingKeys: String, CodingKey {
        case key
        case displayName = "display_name"
        case percent
        case percentOfLimit = "percent_of_limit"
    }

    public init(key: String? = nil, displayName: String? = nil, percent: Double? = nil, percentOfLimit: Double? = nil) {
        self.key = key
        self.displayName = displayName
        self.percent = percent
        self.percentOfLimit = percentOfLimit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.lenient(String.self, .key)
        displayName = c.lenient(String.self, .displayName)
        percent = c.lenient(Double.self, .percent)
        percentOfLimit = c.lenient(Double.self, .percentOfLimit)
    }
}

public struct Breakdown: Equatable, Sendable, Decodable {
    public var rows: [BreakdownRow]?

    enum CodingKeys: String, CodingKey { case rows }

    public init(rows: [BreakdownRow]? = nil) {
        self.rows = rows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rows = c.lossyArray(BreakdownRow.self, .rows)
    }
}

public struct UsageResponse: Equatable, Sendable, Decodable {
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var sevenDayOpus: UsageWindow?
    public var sevenDaySonnet: UsageWindow?
    public var limits: [UsageLimit]?
    public var spend: Spend?
    public var sevenDayBreakdown: Breakdown?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
        case sevenDayOpus = "seven_day_opus"
        case sevenDaySonnet = "seven_day_sonnet"
        case limits, spend
        case sevenDayBreakdown = "seven_day_breakdown"
    }

    public init(
        fiveHour: UsageWindow? = nil, sevenDay: UsageWindow? = nil, sevenDayOpus: UsageWindow? = nil,
        sevenDaySonnet: UsageWindow? = nil, limits: [UsageLimit]? = nil, spend: Spend? = nil,
        sevenDayBreakdown: Breakdown? = nil
    ) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.sevenDayOpus = sevenDayOpus
        self.sevenDaySonnet = sevenDaySonnet
        self.limits = limits
        self.spend = spend
        self.sevenDayBreakdown = sevenDayBreakdown
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiveHour = c.lenient(UsageWindow.self, .fiveHour)
        sevenDay = c.lenient(UsageWindow.self, .sevenDay)
        sevenDayOpus = c.lenient(UsageWindow.self, .sevenDayOpus)
        sevenDaySonnet = c.lenient(UsageWindow.self, .sevenDaySonnet)
        limits = c.lossyArray(UsageLimit.self, .limits)
        spend = c.lenient(Spend.self, .spend)
        sevenDayBreakdown = c.lenient(Breakdown.self, .sevenDayBreakdown)
    }

    /// Throws only when the body isn't a JSON object.
    public static func decode(_ data: Data) throws -> UsageResponse {
        try JSONDecoder().decode(UsageResponse.self, from: data)
    }
}

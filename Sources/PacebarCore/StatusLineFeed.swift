import Foundation

/// One of the `rate_limits` windows Claude Code passes to a status line command:
/// `used_percentage` (0 to 100, capped by Claude Code) and `resets_at` (epoch seconds).
public struct StatusLineWindow: Codable, Equatable, Sendable {
    public var usedPercentage: Double?
    public var resetsAt: Date?

    enum CodingKeys: String, CodingKey {
        case usedPercentage = "used_percentage"
        case resetsAt = "resets_at"
    }

    public init(usedPercentage: Double? = nil, resetsAt: Date? = nil) {
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Claude Code caps the percentage at 100. Clamping here keeps a bad value from reaching the rows.
        usedPercentage = c.lenient(Double.self, .usedPercentage).flatMap { $0.isFinite ? min(max($0, 0), 100) : nil }
        resetsAt = c.lenientDate(.resetsAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(usedPercentage, forKey: .usedPercentage)
        try c.encodeIfPresent(resetsAt?.timeIntervalSince1970, forKey: .resetsAt)
    }

    /// Nil when Claude Code sent no percentage.
    public var usageWindow: UsageWindow? {
        usedPercentage.map { UsageWindow(utilization: $0, resetsAt: resetsAt) }
    }
}

/// The gateway-only spend limit. It is parsed and stored, and no row reads it.
public struct StatusLineSpendLimit: Codable, Equatable, Sendable {
    public var usedPercentage: Double?
    public var resetsAt: Date?
    public var usedUSD: Double?
    public var limitUSD: Double?
    public var period: String?

    enum CodingKeys: String, CodingKey {
        case usedPercentage = "used_percentage"
        case resetsAt = "resets_at"
        case usedUSD = "used_usd"
        case limitUSD = "limit_usd"
        case period
    }

    public init(usedPercentage: Double? = nil, resetsAt: Date? = nil, usedUSD: Double? = nil, limitUSD: Double? = nil, period: String? = nil) {
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
        self.usedUSD = usedUSD
        self.limitUSD = limitUSD
        self.period = period
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedPercentage = c.lenient(Double.self, .usedPercentage)
        resetsAt = c.lenientDate(.resetsAt)
        usedUSD = c.lenient(Double.self, .usedUSD)
        limitUSD = c.lenient(Double.self, .limitUSD)
        period = c.lenient(String.self, .period)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(usedPercentage, forKey: .usedPercentage)
        try c.encodeIfPresent(resetsAt?.timeIntervalSince1970, forKey: .resetsAt)
        try c.encodeIfPresent(usedUSD, forKey: .usedUSD)
        try c.encodeIfPresent(limitUSD, forKey: .limitUSD)
        try c.encodeIfPresent(period, forKey: .period)
    }
}

public struct StatusLineRateLimits: Codable, Equatable, Sendable {
    public var fiveHour: StatusLineWindow?
    public var sevenDay: StatusLineWindow?
    public var spendLimit: StatusLineSpendLimit?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
        case spendLimit = "spend_limit"
    }

    public init(fiveHour: StatusLineWindow? = nil, sevenDay: StatusLineWindow? = nil, spendLimit: StatusLineSpendLimit? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.spendLimit = spendLimit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiveHour = c.lenient(StatusLineWindow.self, .fiveHour)
        sevenDay = c.lenient(StatusLineWindow.self, .sevenDay)
        spendLimit = c.lenient(StatusLineSpendLimit.self, .spendLimit)
    }

    /// Whether the 5-hour or weekly window has a percentage. Only those two feed the rows.
    public var hasWindows: Bool {
        fiveHour?.usedPercentage != nil || sevenDay?.usedPercentage != nil
    }
}

/// What the status line command saves: the rate limits from one Claude Code payload and when they were observed.
public struct StatusLineReading: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// When Claude Code received these numbers: the session transcript's modification time, never later than `writtenAt`.
    public var observedAt: Date
    public var writtenAt: Date
    public var rateLimits: StatusLineRateLimits

    enum CodingKeys: String, CodingKey {
        case version
        case observedAt = "observed_at"
        case writtenAt = "written_at"
        case rateLimits = "rate_limits"
    }

    public init(observedAt: Date, writtenAt: Date, rateLimits: StatusLineRateLimits, version: Int = currentVersion) {
        self.version = version
        self.observedAt = observedAt
        self.writtenAt = writtenAt
        self.rateLimits = rateLimits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenient(Int.self, .version) ?? Self.currentVersion
        guard let observed = c.lenientDate(.observedAt) else {
            throw DecodingError.keyNotFound(CodingKeys.observedAt, .init(codingPath: c.codingPath, debugDescription: "observed_at is missing"))
        }
        guard let written = c.lenientDate(.writtenAt) else {
            throw DecodingError.keyNotFound(CodingKeys.writtenAt, .init(codingPath: c.codingPath, debugDescription: "written_at is missing"))
        }
        observedAt = observed
        writtenAt = written
        rateLimits = try c.decode(StatusLineRateLimits.self, forKey: .rateLimits)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(observedAt.timeIntervalSince1970, forKey: .observedAt)
        try c.encode(writtenAt.timeIntervalSince1970, forKey: .writtenAt)
        try c.encode(rateLimits, forKey: .rateLimits)
    }
}

/// The parts of Claude Code's status line payload that Pacebar reads.
struct StatusLineInput: Decodable {
    var transcriptPath: String?
    var rateLimits: StatusLineRateLimits?

    enum CodingKeys: String, CodingKey {
        case transcriptPath = "transcript_path"
        case rateLimits = "rate_limits"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transcriptPath = c.lenient(String.self, .transcriptPath)
        rateLimits = c.lenient(StatusLineRateLimits.self, .rateLimits)
    }
}

/// The `Pacebar --statusline` mode: Claude Code runs it as a status line command, and it saves the
/// payload's rate limits where the app picks them up.
public enum StatusLineFeed {
    /// The cache folder's name. A constant, so `swift run` (which has no bundle id) and the installed app agree.
    public static let folderName = "io.github.childish-sambino.pacebar"

    public static func url(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Caches/\(folderName)/statusline.json")
    }

    /// Nil when the input isn't a payload with a 5-hour or weekly percentage. Claude Code re-runs the status line
    /// from an idle session with the numbers of its last reply, so `observedAt` is the transcript's modification
    /// time (the moment of that reply) and not `now`.
    public static func reading(
        fromInput input: Data, now: Date, transcriptModified: (String) -> Date? = fileModified
    ) -> StatusLineReading? {
        guard let payload = try? JSONDecoder().decode(StatusLineInput.self, from: input),
              let limits = payload.rateLimits, limits.hasWindows
        else { return nil }
        let modified = payload.transcriptPath.flatMap(transcriptModified)
        return StatusLineReading(observedAt: min(modified ?? now, now), writtenAt: now, rateLimits: limits)
    }

    /// The file's modification date, for absolute paths only.
    public static func fileModified(_ path: String) -> Date? {
        guard path.hasPrefix("/") else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// An older observation never replaces a newer one, and an identical one isn't rewritten.
    public static func shouldWrite(_ new: StatusLineReading, over existing: StatusLineReading?) -> Bool {
        guard let existing else { return true }
        if new.observedAt < existing.observedAt { return false }
        return new.observedAt != existing.observedAt || new.rateLimits != existing.rateLimits
    }

    /// Nil for unreadable data, or a file a newer Pacebar wrote in a format this one doesn't know.
    public static func decode(_ data: Data) -> StatusLineReading? {
        guard let reading = try? JSONDecoder().decode(StatusLineReading.self, from: data),
              reading.version <= StatusLineReading.currentVersion
        else { return nil }
        return reading
    }

    public static func load(at url: URL) -> StatusLineReading? {
        (try? Data(contentsOf: url)).flatMap(decode)
    }

    /// The file's modification date, following a symlink to its target. Nil when there is no such file.
    public static func modificationDate(at url: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return attributes?[.modificationDate] as? Date
    }

    /// "5h 42% · wk 18%", for the windows present. Empty when there are none.
    public static func line(for limits: StatusLineRateLimits) -> String {
        var parts: [String] = []
        if let percent = limits.fiveHour?.usedPercentage { parts.append("5h \(Int(percent.rounded()))%") }
        if let percent = limits.sevenDay?.usedPercentage { parts.append("wk \(Int(percent.rounded()))%") }
        return parts.joined(separator: " · ")
    }

    /// Saves the payload's rate limits when they're the newest on file, and returns the line to print for
    /// the newest reading on file. An idle session's redraw then agrees with the menu bar. Every error is
    /// swallowed: a status line command must never fail the status line.
    public static func run(
        input: Data, fileURL: URL, now: Date, transcriptModified: (String) -> Date? = fileModified
    ) -> String {
        guard let reading = reading(fromInput: input, now: now, transcriptModified: transcriptModified) else { return "" }
        let existing = load(at: fileURL)
        if shouldWrite(reading, over: existing) {
            write(reading, to: fileURL)
            return line(for: reading.rateLimits)
        }
        let newest = existing.flatMap { $0.rateLimits.hasWindows ? $0 : nil } ?? reading
        return line(for: newest.rateLimits)
    }

    private static func write(_ reading: StatusLineReading, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(reading) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

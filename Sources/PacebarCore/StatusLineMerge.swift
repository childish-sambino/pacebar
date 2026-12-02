import Foundation

/// Lays a status line reading over the last usage response, so the rows, ids, pacing, and alerts
/// downstream don't know where the numbers came from. Only the 5-hour and all-models weekly entries
/// change. Model weeks, spend, and the breakdown's names stay as the API sent them.
public enum StatusLineMerge {
    public struct Outcome: Equatable, Sendable {
        public var response: UsageResponse?
        /// Whether the reading was laid over at least one entry of the response (or built the response from nothing).
        public var replacedEntry: Bool
    }

    /// The response the rows are built from: the newest of the two, with the reading's numbers where it is newer.
    public static func merged(api: UsageResponse?, apiAt: Date?, reading: StatusLineReading?) -> UsageResponse? {
        merge(api: api, apiAt: apiAt, reading: reading).response
    }

    public static func merge(api: UsageResponse?, apiAt: Date?, reading: StatusLineReading?) -> Outcome {
        guard let reading else { return Outcome(response: api, replacedEntry: false) }
        if api != nil, let apiAt, apiAt >= reading.observedAt { return Outcome(response: api, replacedEntry: false) }
        return overlay(api: api, reading: reading)
    }

    /// Whether the reading has numbers for an entry the response has. This holds whichever of the two is newer,
    /// so the poll loop's cadence doesn't flip back each time a poll lands after a reply.
    public static func covers(api: UsageResponse?, reading: StatusLineReading?) -> Bool {
        guard let reading else { return false }
        return overlay(api: api, reading: reading).replacedEntry
    }

    private static func overlay(api: UsageResponse?, reading: StatusLineReading) -> Outcome {
        let limits = reading.rateLimits
        guard var response = api else {
            // The same ids as the limits path (session/session, weekly/weekly_all), so alert records carry over.
            let built = UsageResponse(fiveHour: limits.fiveHour?.usageWindow, sevenDay: limits.sevenDay?.usageWindow)
            let any = built.fiveHour != nil || built.sevenDay != nil
            return Outcome(response: any ? built : nil, replacedEntry: any)
        }
        let hasLimits = !(response.limits ?? []).isEmpty

        // Overlays one window: the top-level field and every matching unscoped `limits` entry.
        func apply(_ window: StatusLineWindow?, kind: String, top: WritableKeyPath<UsageResponse, UsageWindow?>) -> Bool {
            guard let window = window?.usageWindow, let percent = window.utilization else { return false }
            var replaced = false
            // With limits present the API decides which rows exist, so a missing top-level window isn't added.
            if !hasLimits || response[keyPath: top] != nil {
                response[keyPath: top] = window
                replaced = true
            }
            for index in (response.limits ?? []).indices {
                guard response.limits?[index].kind == kind, response.limits?[index].scopeModel == nil else { continue }
                let keepsSeverity = sameWindow(response.limits?[index].resetsAt, window.resetsAt)
                response.limits?[index].percent = percent
                response.limits?[index].resetsAt = window.resetsAt
                // A severity belongs to the window it was reported for.
                if !keepsSeverity { response.limits?[index].severity = nil }
                replaced = true
            }
            return replaced
        }

        let weeklyBefore = weeklyReset(of: response)
        let sessionReplaced = apply(limits.fiveHour, kind: "session", top: \.fiveHour)
        let weeklyReplaced = apply(limits.sevenDay, kind: "weekly_all", top: \.sevenDay)
        if weeklyReplaced, let weekly = limits.sevenDay, let percent = weekly.usedPercentage {
            rescaleBreakdown(&response, weeklyPercent: percent, apiReset: weeklyBefore, readingReset: weekly.resetsAt)
        }
        return Outcome(response: response, replacedEntry: sessionReplaced || weeklyReplaced)
    }

    private static func weeklyReset(of response: UsageResponse) -> Date? {
        let entry = (response.limits ?? []).first { $0.kind == "weekly_all" && $0.scopeModel == nil }
        return entry?.resetsAt ?? response.sevenDay?.resetsAt
    }

    /// Resets carry the request's microseconds and the feed's are whole seconds, so an hour apart is the same window,
    /// as in the alert ledger.
    private static func sameWindow(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.timeIntervalSince(b)) < 3600
    }

    /// The breakdown's shares are of the weekly limit, so they follow the new percent in the same week
    /// and mean nothing in another one.
    private static func rescaleBreakdown(_ response: inout UsageResponse, weeklyPercent: Double, apiReset: Date?, readingReset: Date?) {
        guard sameWindow(apiReset, readingReset) else {
            response.sevenDayBreakdown = nil
            return
        }
        for index in (response.sevenDayBreakdown?.rows ?? []).indices {
            if let share = response.sevenDayBreakdown?.rows?[index].percent {
                response.sevenDayBreakdown?.rows?[index].percentOfLimit = (weeklyPercent * share / 100).rounded()
            }
        }
    }
}

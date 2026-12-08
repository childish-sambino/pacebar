import Foundation

/// Sample data shared by the tests and the `--snapshot` renderer.
public enum Fixtures {
    /// 2026-11-28T15:02:00Z.
    public static let now = Date(timeIntervalSince1970: 1_795_878_120)
    /// 2025-11-18T20:00:00Z, a Tuesday, 2:00 PM in Chicago. The dollar-paced scenarios are evaluated here.
    public static let paceNow = Date(timeIntervalSince1970: 1_763_496_000)
    /// The zone the dollar-paced scenarios and their tests read the clock in.
    public static let timeZone = TimeZone(identifier: "America/Chicago")!

    /// Work-time pacing as a user would set it: Mon to Fri, 9 to 5, Thanksgiving week's Thursday and Friday off.
    public static let paceSettings = PacingSettings(
        schedule: WorkSchedule(
            usesHours: true, startMinute: 540, endMinute: 1020,
            daysOff: [DayOffRange(first: LocalDate(year: 2025, month: 11, day: 27), last: LocalDate(year: 2025, month: 11, day: 28))]
        ),
        monthlyByWorkTime: true
    )

    /// `paceSettings` plus a winter break, for the Settings snapshots.
    public static var sampleSettings: PacingSettings {
        var settings = paceSettings
        settings.schedule.daysOff.append(DayOffRange(first: LocalDate(year: 2025, month: 12, day: 24), last: LocalDate(year: 2026, month: 1, day: 1)))
        return settings
    }

    /// A days-off file with three entries (one labeled) and one bad line, for the Settings snapshot.
    public static var sampleDaysOffFile: DaysOffFile.Contents {
        let parsed = DaysOffFile.parse("""
            # Company holidays 2026
            2026-01-19  MLK Day
            2025-12-01
            2026-03-16..2026-03-20
            2026-13-01
            """)
        return DaysOffFile.Contents(entries: parsed.entries, errors: parsed.errors, modified: paceNow)
    }

    // Body of a live Pro-plan response captured with probe.sh.
    public static let liveProJSON = #"""
{
  "five_hour": {
    "utilization": 40.0,
    "resets_at": "2026-11-28T19:50:00.807167+00:00",
    "limit_dollars": null,
    "used_dollars": null,
    "remaining_dollars": null,
    "locked_reason": null
  },
  "seven_day": {
    "utilization": 49.0,
    "resets_at": "2026-12-02T11:00:00.807189+00:00",
    "limit_dollars": null,
    "used_dollars": null,
    "remaining_dollars": null,
    "locked_reason": null
  },
  "seven_day_oauth_apps": null,
  "seven_day_opus": null,
  "seven_day_sonnet": null,
  "seven_day_cowork": null,
  "seven_day_omelette": null,
  "tangelo": null,
  "iguana_necktie": null,
  "omelette_promotional": null,
  "nimbus_quill": null,
  "cinder_cove": null,
  "copper_kite": null,
  "brass_thimble": null,
  "harbor_lantern": null,
  "maple_sundial": null,
  "wattle_ember": null,
  "promo_credits": null,
  "amber_ladder": null,
  "granite_teacup": null,
  "amber_cistern": null,
  "amber_cistern_offer": null,
  "juniper_tide": null,
  "cedar_ember": null,
  "starry_waterfall": null,
  "amber_gauge": null,
  "pace": null,
  "indicator": null,
  "message_limit": null,
  "usage_scopes": null,
  "extra_usage": {
    "is_enabled": false,
    "monthly_limit": null,
    "used_credits": null,
    "utilization": null,
    "currency": null,
    "decimal_places": null,
    "disabled_reason": null,
    "user_disabled": false,
    "spend_limit_reached": false,
    "credits_can_pay": "no",
    "credits_ever_enabled": false,
    "daily": null,
    "weekly": null
  },
  "limits": [
    {
      "kind": "session",
      "group": "session",
      "percent": 40,
      "severity": "normal",
      "resets_at": "2026-11-28T19:50:00.807167+00:00",
      "scope": null,
      "is_active": false
    },
    {
      "kind": "weekly_all",
      "group": "weekly",
      "percent": 49,
      "severity": "normal",
      "resets_at": "2026-12-02T11:00:00.807189+00:00",
      "scope": null,
      "is_active": true
    }
  ],
  "spend": {
    "used": {
      "amount_minor": 0,
      "currency": "USD",
      "exponent": 2
    },
    "limit": null,
    "percent": 0,
    "severity": "normal",
    "enabled": false,
    "disabled_reason": null,
    "cap": null,
    "balance": null,
    "auto_reload": null,
    "disclaimer": "Usage credits cover you when you hit your plan limits. [Learn more](https://support.claude.com/articles/12429409)",
    "can_purchase_credits": false,
    "can_toggle": false
  },
  "member_dashboard_available": false,
  "usage_credits_settings_path": null,
  "seven_day_breakdown": {
    "as_of": "2026-11-28T15:01:27.821692+00:00",
    "window_started_at": "2026-11-25T11:00:00.807189+00:00",
    "rows": [
      {
        "key": "claude_code",
        "display_name": "Claude Code",
        "percent": 99,
        "percent_of_limit": 48
      },
      {
        "key": "chat",
        "display_name": "Chats",
        "percent": 0,
        "percent_of_limit": 0
      },
      {
        "key": "cowork",
        "display_name": "Cowork",
        "percent": 1,
        "percent_of_limit": 1
      },
      {
        "key": "other",
        "display_name": "Other",
        "percent": 0,
        "percent_of_limit": 0
      }
    ]
  },
  "weekly_scoped_shares": null
}
"""#

    // Synthetic, built on the shape the Claude Code binary references. The
    // spend.limit shape is assumed to match spend.used.
    public static let spendOnlyJSON = #"""
    {"five_hour": null, "seven_day": null,
     "limits": [{"kind": "spend", "group": "monthly", "percent": 54, "severity": "normal", "resets_at": "2026-12-01T06:00:00.000000+00:00", "scope": null, "is_active": true}],
     "spend": {"used": {"amount_minor": 27140, "currency": "USD", "exponent": 2}, "limit": {"amount_minor": 50000, "currency": "USD", "exponent": 2}, "percent": 54, "severity": "normal", "enabled": true},
     "seven_day_breakdown": null}
    """#

    // Synthetic, built on the shape of a live response's weekly_scoped entries: one per model,
    // named by scope.model.display_name.
    public static let scopedWeeklyJSON = #"""
    {"five_hour": {"utilization": 40.0, "resets_at": "2026-11-28T19:50:00.807167+00:00"},
     "seven_day": {"utilization": 49.0, "resets_at": "2026-12-02T11:00:00.807189+00:00"},
     "limits": [
      {"kind": "session", "group": "session", "percent": 40, "severity": "normal", "resets_at": "2026-11-28T19:50:00.807167+00:00", "scope": null, "is_active": false},
      {"kind": "weekly_all", "group": "weekly", "percent": 49, "severity": "normal", "resets_at": "2026-12-02T11:00:00.807189+00:00", "scope": null, "is_active": true},
      {"kind": "weekly_scoped", "group": "weekly", "percent": 85, "severity": "normal", "resets_at": "2026-12-02T11:00:00.807189+00:00", "scope": {"model": {"display_name": "Fable"}}, "is_active": false},
      {"kind": "weekly_scoped", "group": "weekly", "percent": 82, "severity": "normal", "resets_at": "2026-12-02T11:00:00.807189+00:00", "scope": {"model": {"display_name": "Sonnet"}}, "is_active": false}
     ],
     "seven_day_breakdown": null}
    """#

    // Synthetic, in the shape of a captured Claude Code status line payload.
    public static let statusLineInputJSON = #"""
    {"session_id": "00000000-0000-0000-0000-000000000000",
     "transcript_path": "/Users/example/.claude/projects/-Users-example-app/00000000-0000-0000-0000-000000000000.jsonl",
     "cwd": "/Users/example/app",
     "prompt_id": "00000000-0000-0000-0000-000000000001",
     "effort": {"level": "high"},
     "session_name": "Example session",
     "model": {"id": "claude-example-1", "display_name": "Example 1"},
     "workspace": {"current_dir": "/Users/example/app", "project_dir": "/Users/example/app", "added_dirs": [],
                   "repo": {"host": "github.com", "owner": "example", "name": "app"}},
     "version": "2.1.333",
     "output_style": {"name": "Concise"},
     "cost": {"total_cost_usd": 0.24, "total_duration_ms": 11836, "total_api_duration_ms": 1714, "total_lines_added": 0, "total_lines_removed": 0},
     "context_window": {"total_input_tokens": 46245, "total_output_tokens": 4, "context_window_size": 1000000,
                        "current_usage": {"input_tokens": 2, "output_tokens": 4, "cache_creation_input_tokens": 29474, "cache_read_input_tokens": 16769},
                        "used_percentage": 5, "remaining_percentage": 95},
     "exceeds_200k_tokens": false,
     "prompt_cache": {"warm": true, "caching_observed": true, "ttl": "1h", "expires_at": 1795881720, "requests": 1, "misses": 0,
                      "expected_rebuilds": 0, "hit_ratio": 0.36, "cache_write_tokens": 29474, "miss_recache_tokens": 0,
                      "last_miss_at": null, "last_miss_cause": null, "miss_causes": {}, "recache_tokens_if_cold": 46245},
     "fast_mode": false,
     "thinking": {"enabled": true},
     "rate_limits": {"five_hour": {"used_percentage": 23.5, "resets_at": 1795895400},
                     "seven_day": {"used_percentage": 41.2, "resets_at": 1796209200}}}
    """#

    public enum Scenario: String, CaseIterable, Sendable {
        case normal
        case nearLimit = "near-limit"
        case overLimit = "over-limit"
        case aheadOfPace = "ahead-of-pace"
        case aheadOfPaceWeekly = "ahead-of-pace-weekly"
        case stale
        case staleCritical = "stale-critical"
        case spendOnly = "spend-only"
        case scopedWeekly = "scoped-weekly"
        case rateLimited = "rate-limited"
        case rateLimitedNoData = "rate-limited-no-data"
        case loading
        case proWithSpend = "pro-with-spend"
        case spendOnPace = "spend-on-pace"
        case spendUnderPace = "spend-under-pace"
        case spendOverPace = "spend-over-pace"
        case spendEarlyInMonth = "spend-early-in-month"
        case spendWeekend = "spend-weekend"
        case spendSpentToday = "spend-spent-today"
        case spendOffHoursAhead = "spend-off-hours-ahead"
        case spendStale = "spend-stale"
        case staleRateLimited = "stale-rate-limited"
        case statusLineFeed = "status-line-feed"

        /// The moment the scenario is drawn at.
        public var now: Date {
            switch self {
            case .spendOnPace, .spendUnderPace, .spendOverPace, .spendSpentToday, .spendStale: Fixtures.paceNow
            case .spendEarlyInMonth: Date(timeIntervalSince1970: 1_762_185_600)
            case .spendWeekend: Date(timeIntervalSince1970: 1_763_834_400)
            case .spendOffHoursAhead: Date(timeIntervalSince1970: 1_762_624_800)
            // 11:02 AM Central, so the footer times have two-digit hours.
            case .staleRateLimited: Fixtures.now.addingTimeInterval(2 * 3600)
            default: Fixtures.now
            }
        }

        /// Only the dollar-paced scenarios have opted into work time.
        public var pacing: PacingSettings {
            switch self {
            case .spendOnPace, .spendUnderPace, .spendOverPace, .spendEarlyInMonth, .spendWeekend, .spendSpentToday, .spendOffHoursAhead, .spendStale: Fixtures.paceSettings
            default: .default
            }
        }
    }

    /// Every scenario is evaluated at its `now`; the reset times are set relative
    /// to it, so elapsed fractions and projections are deterministic.
    public static func state(
        _ scenario: Scenario, locale: Locale = Locale(identifier: "en_US"), spendLabel: SpendLabelStyle = .dollars
    ) -> UsageViewState {
        let now = scenario.now
        var pacing = scenario.pacing
        pacing.spendLabel = spendLabel
        let initial = UsageViewState.initial.repaced(pacing, timeZone: timeZone)
        let recent = now.addingTimeInterval(-60)
        let hours: (Double) -> TimeInterval = { $0 * 3600 }
        let calm = live(sessionLeft: hours(2.5), weeklyLeft: hours(72))
        switch scenario {
        case .normal:
            return initial.applying(.success(calm), at: recent, locale: locale)
        case .nearLimit:
            let response = live(session: 86, weekly: 71, sessionLeft: hours(2), weeklyLeft: hours(48))
            return initial.applying(.success(response), at: recent, locale: locale)
        case .overLimit:
            return initial.applying(.success(overLimit()), at: recent, locale: locale)
        case .aheadOfPace:
            let response = live(session: 62, sessionLeft: hours(3.5), weeklyLeft: hours(72))
            return initial.applying(.success(response), at: recent, locale: locale)
        case .aheadOfPaceWeekly:
            // The weekly limit lands on another day, so the projection line is at its longest.
            let response = live(session: 30, weekly: 70, sessionLeft: hours(3), weeklyLeft: hours(96))
            return initial.applying(.success(response), at: recent, locale: locale)
        case .rateLimited:
            return initial
                .applying(.success(calm), at: recent, locale: locale)
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(360))
        case .rateLimitedNoData:
            return initial
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(360))
        case .staleRateLimited:
            // Fetched at 10:57 and rate-limited since, with the retry at 11:08.
            return initial
                .applying(.success(calm), at: now.addingTimeInterval(-5 * 60), locale: locale)
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(360))
        case .stale:
            return initial
                .applying(.success(calm), at: now.addingTimeInterval(-25 * 60), locale: locale)
                .applying(.failure(.tokenExpired), at: now, locale: locale)
        case .staleCritical:
            return initial
                .applying(.success(overLimit()), at: now.addingTimeInterval(-5 * 60), locale: locale)
                .applying(.failure(.offline), at: now, locale: locale)
        case .spendOnly:
            let response = try! UsageResponse.decode(Data(spendOnlyJSON.utf8))
            return initial.applying(.success(response), at: recent, locale: locale)
        case .scopedWeekly:
            let response = try! UsageResponse.decode(Data(scopedWeeklyJSON.utf8))
            return initial.applying(.success(response), at: recent, locale: locale)
        case .spendOnPace:
            return initial.applying(.success(spendNullReset(usedMinor: 63000, percent: 63)), at: recent, locale: locale)
        case .spendUnderPace:
            return initial.applying(.success(spendNullReset(usedMinor: 40000, percent: 40)), at: recent, locale: locale)
        case .spendOverPace:
            return initial.applying(.success(spendNullReset(usedMinor: 76000, percent: 76)), at: recent, locale: locale)
        case .spendEarlyInMonth:
            return initial.applying(.success(spendNullReset(usedMinor: 20000, percent: 20)), at: recent, locale: locale)
        case .spendWeekend:
            return initial.applying(.success(spendNullReset(usedMinor: 78000, percent: 78)), at: recent, locale: locale)
        case .spendSpentToday:
            // In band and ahead, with today's share spent.
            return initial.applying(.success(spendNullReset(usedMinor: 68000, percent: 68)), at: recent, locale: locale)
        case .spendOffHoursAhead:
            // Saturday Nov 8 at noon, in band and $12 ahead, with no work time left today.
            return initial.applying(.success(spendNullReset(usedMinor: 29000, percent: 29)), at: recent, locale: locale)
        case .spendStale:
            // Over pace as of 1:40 PM and rate-limited since, with the retry at 2:05: stale on a spend-only seat.
            return initial
                .applying(.success(spendNullReset(usedMinor: 76000, percent: 76)), at: now.addingTimeInterval(-20 * 60), locale: locale)
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(300))
        case .loading:
            return UsageViewState(isFetching: true)
        case .proWithSpend:
            return initial.applying(.success(proWithSpend(left: calm)), at: recent, locale: locale)
        case .statusLineFeed:
            // The last poll was nine minutes ago, and a reply 30 seconds ago supplied newer session and weekly numbers.
            let limits = StatusLineRateLimits(
                fiveHour: StatusLineWindow(usedPercentage: 52, resetsAt: now.addingTimeInterval(hours(2.5))),
                sevenDay: StatusLineWindow(usedPercentage: 50, resetsAt: now.addingTimeInterval(hours(72)))
            )
            let seen = now.addingTimeInterval(-30)
            return initial
                .applying(.success(calm), at: now.addingTimeInterval(-9 * 60), locale: locale)
                .applyingFeed(StatusLineReading(observedAt: seen, writtenAt: seen, rateLimits: limits))
        }
    }

    /// A spend-only account (a Team or Enterprise seat) whose monthly spend reports no reset time.
    static func spendNullReset(usedMinor: Int, percent: Double, limitMinor: Int = 100_000) -> UsageResponse {
        let money = { (minor: Int) in Money(amountMinor: minor, currency: "USD", exponent: 2) }
        return UsageResponse(
            limits: [UsageLimit(kind: "spend", group: "monthly", severity: "normal", percent: percent)],
            spend: Spend(used: money(usedMinor), limit: money(limitMinor), percent: percent, severity: "normal", enabled: true)
        )
    }

    /// A Pro account whose usage credits are on: the live body plus a monthly spend row
    /// that reports no reset time.
    static func proWithSpend(left response: UsageResponse? = nil) -> UsageResponse {
        var response = response ?? live()
        let money = { (minor: Int) in Money(amountMinor: minor, currency: "USD", exponent: 2) }
        response.spend = Spend(used: money(1250), limit: money(5000), percent: 25, severity: "normal", enabled: true)
        response.limits = (response.limits ?? []) + [UsageLimit(kind: "spend", group: "monthly", severity: "normal", percent: 25)]
        return response
    }

    private static func overLimit() -> UsageResponse {
        live(session: 104, weekly: 97, sessionLeft: 100 * 60, weeklyLeft: 36 * 3600)
    }

    /// The live body, with the session and weekly percents and time left overridden when
    /// given. Breakdown shares are rescaled so the weekly caption agrees with the bar.
    static func live(session: Double? = nil, weekly: Double? = nil, sessionLeft: TimeInterval? = nil, weeklyLeft: TimeInterval? = nil) -> UsageResponse {
        var response = try! UsageResponse.decode(Data(liveProJSON.utf8))
        if let session {
            response.fiveHour?.utilization = session
            for i in response.limits?.indices ?? 0..<0 where response.limits?[i].kind == "session" {
                response.limits?[i].percent = session
            }
        }
        if let sessionLeft {
            let reset = now.addingTimeInterval(sessionLeft)
            response.fiveHour?.resetsAt = reset
            for i in response.limits?.indices ?? 0..<0 where response.limits?[i].kind == "session" {
                response.limits?[i].resetsAt = reset
            }
        }
        if let weekly {
            response.sevenDay?.utilization = weekly
            for i in response.limits?.indices ?? 0..<0 where response.limits?[i].kind == "weekly_all" {
                response.limits?[i].percent = weekly
            }
            for i in response.sevenDayBreakdown?.rows?.indices ?? 0..<0 {
                if let share = response.sevenDayBreakdown?.rows?[i].percent {
                    response.sevenDayBreakdown?.rows?[i].percentOfLimit = (weekly * share / 100).rounded()
                }
            }
        }
        if let weeklyLeft {
            let reset = now.addingTimeInterval(weeklyLeft)
            response.sevenDay?.resetsAt = reset
            for i in response.limits?.indices ?? 0..<0 where response.limits?[i].kind == "weekly_all" {
                response.limits?[i].resetsAt = reset
            }
        }
        return response
    }
}

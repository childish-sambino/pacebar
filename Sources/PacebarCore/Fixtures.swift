import Foundation

/// Sample data shared by the tests and the `--snapshot` renderer.
public enum Fixtures {
    /// 2026-11-28T15:02:00Z.
    public static let now = Date(timeIntervalSince1970: 1_795_878_120)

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
    }

    /// Every scenario is evaluated at `Fixtures.now`; the reset times are set relative
    /// to it, so elapsed fractions and projections are deterministic.
    public static func state(_ scenario: Scenario, locale: Locale = Locale(identifier: "en_US")) -> UsageViewState {
        let recent = now.addingTimeInterval(-60)
        let hours: (Double) -> TimeInterval = { $0 * 3600 }
        let calm = live(sessionLeft: hours(2.5), weeklyLeft: hours(72))
        switch scenario {
        case .normal:
            return UsageViewState.initial.applying(.success(calm), at: recent, locale: locale)
        case .nearLimit:
            let response = live(session: 86, weekly: 71, sessionLeft: hours(2), weeklyLeft: hours(48))
            return UsageViewState.initial.applying(.success(response), at: recent, locale: locale)
        case .overLimit:
            return UsageViewState.initial.applying(.success(overLimit()), at: recent, locale: locale)
        case .aheadOfPace:
            let response = live(session: 62, sessionLeft: hours(3.5), weeklyLeft: hours(72))
            return UsageViewState.initial.applying(.success(response), at: recent, locale: locale)
        case .aheadOfPaceWeekly:
            // The weekly limit lands on another day, so the projection line is at its longest.
            let response = live(session: 30, weekly: 70, sessionLeft: hours(3), weeklyLeft: hours(96))
            return UsageViewState.initial.applying(.success(response), at: recent, locale: locale)
        case .rateLimited:
            return UsageViewState.initial
                .applying(.success(calm), at: recent, locale: locale)
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(360))
        case .rateLimitedNoData:
            return UsageViewState.initial
                .applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: locale, nextCheck: now.addingTimeInterval(360))
        case .stale:
            return UsageViewState.initial
                .applying(.success(calm), at: now.addingTimeInterval(-25 * 60), locale: locale)
                .applying(.failure(.tokenExpired), at: now, locale: locale)
        case .staleCritical:
            return UsageViewState.initial
                .applying(.success(overLimit()), at: now.addingTimeInterval(-5 * 60), locale: locale)
                .applying(.failure(.offline), at: now, locale: locale)
        case .spendOnly:
            let response = try! UsageResponse.decode(Data(spendOnlyJSON.utf8))
            return UsageViewState.initial.applying(.success(response), at: recent, locale: locale)
        case .scopedWeekly:
            let response = try! UsageResponse.decode(Data(scopedWeeklyJSON.utf8))
            return UsageViewState.initial.applying(.success(response), at: recent, locale: locale)
        case .loading:
            return UsageViewState(isFetching: true)
        }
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

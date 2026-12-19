import AppKit
import PacebarCore
import Foundation
import Observation
@preconcurrency import UserNotifications
import os

/// The real Keychain read: `/usr/bin/security`. A Keychain prompt keeps it running until
/// the user answers, so it is never terminated. The item is pinned to the macOS account name,
/// which is how Claude Code names it, so a stray item under another account is never returned.
enum SecurityTool {
    private struct Running: @unchecked Sendable {
        let process: Process
        let pipe: Pipe
    }

    static func read() async -> Result<Data, FetchProblem> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-a", NSUserName(), "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // `waitUntilExit()` on a dispatch thread can miss the exit and block forever, which wedges every later
        // read behind it. The termination handler fires from the exit itself, so wait on that instead.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return .failure(.keychain(-1))
        }
        // Drain stdout while the process runs, so a large item can't fill the pipe and stall the child.
        let running = Running(process: process, pipe: pipe)
        let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data, Never>) in
            DispatchQueue.global().async {
                let data = running.pipe.fileHandleForReading.readDataToEndOfFile()
                exited.wait()
                continuation.resume(returning: data)
            }
        }
        switch process.terminationStatus {
        case 0: return .success(data)
        case 44: return .failure(.signedOut)
        case let status: return .failure(.keychain(status))
        }
    }
}

struct UsageClient: Sendable {
    private let session: URLSession
    private let keychain = KeychainReader { await SecurityTool.read() }

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    /// The result, and the HTTP status when the usage service answered, for the poll log.
    func fetch(_ trigger: ReadTrigger) async -> (result: FetchResult, httpStatus: Int?) {
        let stored: Data
        switch await keychain.read(trigger) {
        case .success(let data): stored = data
        case .failure(let problem): return (.failure(problem), nil)
        }
        let token: String
        switch Credentials.token(from: stored, now: Date()) {
        case .success(let value): token = value
        case .failure(let problem): return (.failure(problem), nil)
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
            return (FetchResult.from(status: status, data: data, retryAfter: retryAfter), status)
        } catch {
            if let urlError = error as? URLError, [.notConnectedToInternet, .networkConnectionLost].contains(urlError.code) {
                return (.failure(.offline), nil)
            }
            return (.failure(.network(error.localizedDescription)), nil)
        }
    }
}

@MainActor
struct Notifier {
    private let center = UNUserNotificationCenter.current()
    private let logger: Logger

    init(logger: Logger) {
        self.logger = logger
    }

    func requestAuthorization() async {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            logger.info("notification authorization granted: \(granted, privacy: .public)")
        } catch {
            logger.error("notification authorization failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func isAuthorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    func post(_ alert: Alert, now: Date) async {
        let text = alert.content(now: now, timeZone: .current, locale: .current)
        let content = UNMutableNotificationContent()
        content.title = text.title
        if let body = text.body { content.body = body }
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: alert.notificationID, content: content, trigger: nil))
        } catch {
            logger.error("couldn't post notification: \(error.localizedDescription, privacy: .public)")
        }
    }
}

@MainActor
@Observable
final class UsageStore {
    private(set) var state = UsageViewState.initial
    /// Ticks every 30 s so the menu bar label notices staleness and passed resets between polls, and the days-off file is checked.
    private(set) var clock = Date() {
        didSet { logFreshnessChange() }
    }

    private var ledger: AlertLedger
    private let client = UsageClient()
    private let logger = Logger(subsystem: "io.github.childish-sambino.pacebar", category: "poll")
    private let notifier: Notifier?
    private var pollTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var wakeObserver: (any NSObjectProtocol)?
    private var backoff = RateLimitBackoff()
    private var feedTask: Task<Void, Never>?
    /// The feed file's modification date when it was last read, so an unchanged file isn't read again.
    private var feedModified: Date?
    private var lastPollAttempt: Date?
    private var lastCadence: TimeInterval?
    /// The freshness and data time at the last clock change, so going stale and fresh again are each logged once.
    private var loggedFreshness: Freshness?
    private var loggedDataAt: Date?

    private static let ledgerKey = "alertLedger"
    private static let pacingKey = "pacing"
    private static let settingsSeenKey = "settingsSeen"
    private static let statusLineSeenKey = "statusLineSeen"

    /// What counts as work time. Saved on every change, and the rows are rebuilt from the last response.
    var pacing: PacingSettings {
        didSet {
            if let data = try? JSONEncoder().encode(pacing) { UserDefaults.standard.set(data, forKey: Self.pacingKey) }
            state = state.repaced(pacing, timeZone: .autoupdatingCurrent)
        }
    }

    /// Whether Settings has been opened, which retires the workday hint in the popover.
    private(set) var settingsSeen: Bool

    /// Where the days-off file lives, and what was last read from it. It joins the schedule for pacing but is never saved with `pacing`.
    let daysOffURL: URL
    private(set) var daysOffFile: DaysOffFile.Contents

    /// Where Claude Code's status line command saves the usage it was sent.
    let statusLineFeedURL = StatusLineFeed.url()

    /// Claude Code's user settings file, and what Settings knows about the status line in it. The file is
    /// checked again when its modification date changes, so fixing invalid JSON clears the warning on its own.
    let claudeSettingsURL = ClaudeSettings.url()
    /// The Pacebar the status line command should run.
    let statusLineExecutable = StatusLineInstall.executablePath(for: Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
    private(set) var statusLineSetup = StatusLineSetup.missing
    /// The command Install or Update writes, which Copy Command copies.
    private(set) var statusLineCommand = ""
    private(set) var statusLineError: String?
    private(set) var statusLineErrorOffersCopy = false
    /// The settings file's modification date when it was last inspected. A status line reading newer than this came
    /// from a command Settings can't see.
    private(set) var claudeSettingsModified: Date?
    /// Whether Settings has been opened since the status line section was added, which retires the popover's link to it.
    private(set) var statusLineSeen: Bool

    init() {
        notifier = Bundle.main.bundleIdentifier != nil ? Notifier(logger: logger) : nil
        ledger = UserDefaults.standard.data(forKey: Self.ledgerKey)
            .flatMap { try? JSONDecoder().decode(AlertLedger.self, from: $0) } ?? AlertLedger()
        let saved = PacingSettings.decode(UserDefaults.standard.data(forKey: Self.pacingKey))
        pacing = saved
        settingsSeen = UserDefaults.standard.bool(forKey: Self.settingsSeenKey)
        statusLineSeen = UserDefaults.standard.bool(forKey: Self.statusLineSeenKey)
        let url = DaysOffFile.url()
        let file = DaysOffFile.load(at: url)
        daysOffURL = url
        daysOffFile = file
        state = UsageViewState.initial.repaced(saved, timeZone: .autoupdatingCurrent, fileDaysOff: file.ranges)
        refreshStatusLineSetup()
    }

    /// The settings file the edit lands in: the target when the file is a symlink.
    var claudeSettingsTarget: URL { claudeSettingsURL.resolvingSymlinksInPath() }

    func refreshStatusLineSetup() {
        claudeSettingsModified = DaysOffFile.modificationDate(at: claudeSettingsURL)
        let data = try? Data(contentsOf: claudeSettingsTarget)
        statusLineSetup = StatusLineInstall.inspect(data, executable: statusLineExecutable)
        statusLineCommand = StatusLineInstall.commandToInstall(settings: data, executable: statusLineExecutable)
    }

    /// Re-inspects settings.json when it appeared, vanished, or was edited.
    func checkClaudeSettings() {
        guard DaysOffFile.modificationDate(at: claudeSettingsURL) != claudeSettingsModified else { return }
        refreshStatusLineSetup()
    }

    func installStatusLine() { performStatusLine(.install) }

    func removeStatusLine() { performStatusLine(.remove) }

    private func performStatusLine(_ action: StatusLineInstall.Action) {
        statusLineError = nil
        statusLineErrorOffersCopy = false
        let backups = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(StatusLineFeed.folderName)/settings-backups", isDirectory: true)
        let result = StatusLineInstall.perform(
            action, settingsURL: claudeSettingsURL, backupsFolder: backups, executable: statusLineExecutable, now: Date()
        )
        if case .failure(let failure) = result {
            statusLineError = failure.message(path: DaysOffFile.displayPath(claudeSettingsTarget))
            statusLineErrorOffersCopy = failure == .unsafeEdit
            logger.error("status line \(String(describing: action), privacy: .public) failed: \(String(describing: failure), privacy: .public)")
        }
        refreshStatusLineSetup()
    }

    func openClaudeSettings() {
        NSWorkspace.shared.open(claudeSettingsTarget)
    }

    /// Whether the popover offers the status line while the numbers are rate-limited or stale.
    var suggestsStatusLine: Bool {
        if case .notInstalled = statusLineSetup.install { return !statusLineSeen }
        return false
    }

    /// Re-reads the days-off file when it appeared, vanished, was edited, or couldn't be read last time, and re-paces the rows.
    func checkDaysOffFile() {
        guard DaysOffFile.needsReload(current: daysOffFile, modifiedNow: DaysOffFile.modificationDate(at: daysOffURL)) else { return }
        let loaded = DaysOffFile.load(at: daysOffURL)
        guard loaded != daysOffFile else { return }
        daysOffFile = loaded
        state = state.repaced(pacing, timeZone: .autoupdatingCurrent, fileDaysOff: loaded.ranges)
    }

    /// Opens the days-off file in its default app, creating it first with a comment that shows the format.
    func openDaysOffFile() {
        do {
            try DaysOffFile.createIfMissing(at: daysOffURL)
        } catch {
            logger.error("couldn't create the days-off file: \(error.localizedDescription, privacy: .public)")
            daysOffFile.readError = "Couldn't create \(daysOffURL.lastPathComponent): \(error.localizedDescription)"
            return
        }
        checkDaysOffFile()
        NSWorkspace.shared.open(daysOffURL)
    }

    /// Opens Terminal running Claude Code in the days-off file's folder, with the prompt that has it find
    /// the holidays and time off and write them into the file.
    func askClaudeCode() {
        do {
            try DaysOffFile.createIfMissing(at: daysOffURL)
            let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent(Bundle.main.bundleIdentifier ?? "pacebar", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let script = folder.appendingPathComponent("ask-claude.command")
            let prompt = DaysOffFile.claudePrompt(path: DaysOffFile.displayPath(daysOffURL))
            let text = DaysOffFile.claudeCodeScript(prompt: prompt, directory: daysOffURL.deletingLastPathComponent().path)
            try Data(text.utf8).write(to: script, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            checkDaysOffFile()
            NSWorkspace.shared.open(script)
        } catch {
            logger.error("couldn't start Claude Code: \(error.localizedDescription, privacy: .public)")
            daysOffFile.readError = "Couldn't start Claude Code: \(error.localizedDescription)"
        }
    }

    /// Called each time the Settings window opens: retires the hint and drops days off that are behind every pacing window.
    /// Only the saved list is pruned; the file is left alone.
    func settingsAppeared(now: Date) {
        checkDaysOffFile()
        refreshStatusLineSetup()
        statusLineError = nil
        statusLineErrorOffersCopy = false
        if !statusLineSeen {
            statusLineSeen = true
            UserDefaults.standard.set(true, forKey: Self.statusLineSeenKey)
        }
        if !settingsSeen {
            settingsSeen = true
            UserDefaults.standard.set(true, forKey: Self.settingsSeenKey)
        }
        let cutoff = PacingSettings.daysOffCutoff(now: now, timeZone: .autoupdatingCurrent)
        let pruned = pacing.schedule.pruningDaysOff(endedBefore: cutoff)
        if pruned != pacing.schedule { pacing.schedule = pruned }
    }

    func start() {
        guard pollTask == nil else { return }
        // Alerts only record as fired once permission exists, so polling doesn't wait on the prompt.
        Task { await notifier?.requestAuthorization() }
        pollTask = Task {
            while !Task.isCancelled {
                // The loop ticks and the cadence decides: a fresh reading from Claude Code's status line slows the polling,
                // and so does an account whose only limit is monthly spend.
                if Polling.isDue(
                    now: Date(), lastAttempt: lastPollAttempt, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly
                ) {
                    await refresh()
                }
                logCadenceChange()
                // The suspending clock stops during sleep, so the wake observer's delay decides the first poll after a wake.
                let sleep = Polling.sleepInterval(now: Date(), nextCheck: nextPollTime(now: Date()))
                try? await Task.sleep(for: .seconds(sleep), clock: .suspending)
            }
        }
        feedTask = Task {
            while !Task.isCancelled {
                await checkStatusLineFeed()
                checkClaudeSettings()
                try? await Task.sleep(for: .seconds(Polling.feedCheckInterval), tolerance: .seconds(1), clock: .continuous)
            }
        }
        clockTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30), clock: .continuous)
                clock = Date()
                checkDaysOffFile()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Polling.wakeDelay))
                await self?.refresh()
            }
        }
    }

    /// When the loop next asks for usage, as things stand: the cadence after the last attempt, or the end of the
    /// backoff when that is later.
    private func nextPollTime(now: Date) -> Date? {
        let cadence = Polling.cadence(now: now, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly)
        return Polling.nextPoll(lastAttempt: lastPollAttempt, cadence: cadence, backoffUntil: backoff.nextCheck)
    }

    private func logCadenceChange() {
        let cadence = Polling.cadence(now: Date(), feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly)
        guard cadence != lastCadence else { return }
        lastCadence = cadence
        let text = switch cadence {
        case Polling.feedInterval: "polling every 10 min while Claude Code's status line is sending usage"
        case Polling.spendOnlyInterval: "polling every 5 min: the account's only limit is monthly spend"
        default: "polling every minute"
        }
        logger.notice("\(text, privacy: .public)")
    }

    /// Logs the numbers on screen going stale and becoming fresh again, with their age. It runs on every clock change
    /// (each 30 s tick, poll, and status line reading) and writes only on a change.
    private func logFreshnessChange() {
        let freshness = state.freshness(now: clock)
        let dataAt = state.dataAt
        let previous = loggedFreshness
        let previousDataAt = loggedDataAt
        loggedFreshness = freshness
        loggedDataAt = dataAt
        if freshness == .stale, previous != .stale, let dataAt {
            let age = Int(clock.timeIntervalSince(dataAt))
            let limit = Int(state.staleAfter)
            logger.notice("numbers stale: \(age, privacy: .public) s old, past the \(limit, privacy: .public) s limit")
        } else if freshness == .fresh, previous == .stale, let previousDataAt {
            let age = Int(clock.timeIntervalSince(previousDataAt))
            logger.notice("numbers fresh again: the last ones were \(age, privacy: .public) s old")
        }
    }

    /// Reads the feed file when it changed, lays the reading over the rows, and checks alerts. A reading
    /// that is already stale (the app just started, say) shows but doesn't alert.
    func checkStatusLineFeed() async {
        let modified = StatusLineFeed.modificationDate(at: statusLineFeedURL)
        guard modified != feedModified else { return }
        feedModified = modified
        guard let reading = StatusLineFeed.load(at: statusLineFeedURL) else { return }
        let next = state.applyingFeed(reading)
        guard next != state else { return }
        state = next
        clock = Date()
        if Polling.feedIsFresh(observedAt: reading.observedAt, now: clock) { await evaluateAlerts(now: clock) }
    }

    /// `.explicit` is the Refresh button; it is the only trigger that may read the Keychain again after a denial.
    /// Automatic triggers also wait out a rate-limit backoff.
    func refresh(_ trigger: ReadTrigger = .automatic) async {
        guard backoff.allows(trigger, now: Date()) else { return }
        guard !state.isFetching else { return }
        let attempt = Date()
        lastPollAttempt = attempt
        state.isFetching = true
        var (result, httpStatus) = await client.fetch(trigger)
        if case .failure(let problem) = result, problem.isNetwork {
            // The network is often still coming up (after a wake, say). Retry once before showing a banner.
            let description = String(describing: problem)
            let wait = Int(Polling.networkRetry)
            logger.notice("\(description, privacy: .public), retrying once in \(wait, privacy: .public) s")
            try? await Task.sleep(for: .seconds(Polling.networkRetry))
            (result, httpStatus) = await client.fetch(trigger)
        }
        let now = Date()
        switch result {
        case .success: backoff.recordSuccess(now: now)
        case .failure(.rateLimited(let retryAfter)): backoff.recordRateLimit(retryAfter: retryAfter, now: now)
        default: break
        }
        // Only a 429 puts a next check in the footer; the spacing after a success still gates polling.
        let retryAt = backoff.isLimited ? backoff.nextCheck.map { state.retryAt(lastAttempt: attempt, backoffUntil: $0) } : nil
        state = state.applying(result, at: now, nextCheck: retryAt)
        logPoll(result, httpStatus: httpStatus, trigger: trigger, now: now)
        clock = now
        if case .success = result { await evaluateAlerts(now: now) }
    }

    /// One line per poll at a level macOS keeps: the outcome, the HTTP status when the service answered, any
    /// Retry-After, and when the loop asks next as things stand.
    private func logPoll(_ result: FetchResult, httpStatus: Int?, trigger: ReadTrigger, now: Date) {
        let next = Int((nextPollTime(now: now) ?? now).timeIntervalSince(now).rounded())
        let source = trigger == .explicit ? "refresh" : "poll"
        let http = httpStatus.map { "HTTP \($0)" } ?? "no response"
        let consecutive = backoff.consecutive
        switch result {
        case .success:
            logger.notice("\(source, privacy: .public) ok (\(http, privacy: .public)), next check in \(next, privacy: .public) s")
        case .failure(.rateLimited(let retryAfter)):
            let wait = retryAfter.map { "\(Int($0)) s" } ?? "none"
            logger.notice("\(source, privacy: .public) rate limited (\(http, privacy: .public)): retry-after \(wait, privacy: .public), \(consecutive, privacy: .public) in a row, next check in \(next, privacy: .public) s")
        case .failure(let problem):
            let description = String(describing: problem)
            logger.error("\(source, privacy: .public) failed (\(http, privacy: .public)): \(description, privacy: .public), next check in \(next, privacy: .public) s")
        }
    }

    private func evaluateAlerts(now: Date) async {
        let allowed = await notifier?.isAuthorized() ?? false
        let before = ledger
        let alerts = ledger.evaluate(state.rows, now: now, notificationsAllowed: allowed)
        if ledger != before, let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: Self.ledgerKey)
        }
        for alert in alerts {
            await notifier?.post(alert, now: now)
        }
    }

    func refreshIfOlder(than seconds: TimeInterval) {
        if let dataAt = state.dataAt, Date().timeIntervalSince(dataAt) <= seconds { return }
        Task { await refresh() }
    }
}

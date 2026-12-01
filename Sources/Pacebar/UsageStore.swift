import AppKit
import PacebarCore
import Foundation
import Observation
@preconcurrency import UserNotifications
import os

/// The real Keychain read: `/usr/bin/security`. A Keychain prompt keeps it running until
/// the user answers, so it is never terminated.
enum SecurityTool {
    private struct Running: @unchecked Sendable {
        let process: Process
        let pipe: Pipe
    }

    static func read() async -> Result<Data, FetchProblem> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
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
                running.process.waitUntilExit()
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

    func fetch(_ trigger: ReadTrigger) async -> FetchResult {
        let stored: Data
        switch await keychain.read(trigger) {
        case .success(let data): stored = data
        case .failure(let problem): return .failure(problem)
        }
        let token: String
        switch Credentials.token(from: stored, now: Date()) {
        case .success(let value): token = value
        case .failure(let problem): return .failure(problem)
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
            return FetchResult.from(status: status, data: data, retryAfter: retryAfter)
        } catch {
            if let urlError = error as? URLError, [.notConnectedToInternet, .networkConnectionLost].contains(urlError.code) {
                return .failure(.offline)
            }
            return .failure(.network(error.localizedDescription))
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
    private(set) var clock = Date()

    private var ledger: AlertLedger
    private let client = UsageClient()
    private let logger = Logger(subsystem: "io.github.childish-sambino.pacebar", category: "poll")
    private let notifier: Notifier?
    private var pollTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var wakeObserver: (any NSObjectProtocol)?
    private var backoff = RateLimitBackoff()

    private static let ledgerKey = "alertLedger"
    private static let pacingKey = "pacing"
    private static let settingsSeenKey = "settingsSeen"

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

    init() {
        notifier = Bundle.main.bundleIdentifier != nil ? Notifier(logger: logger) : nil
        ledger = UserDefaults.standard.data(forKey: Self.ledgerKey)
            .flatMap { try? JSONDecoder().decode(AlertLedger.self, from: $0) } ?? AlertLedger()
        let saved = PacingSettings.decode(UserDefaults.standard.data(forKey: Self.pacingKey))
        pacing = saved
        settingsSeen = UserDefaults.standard.bool(forKey: Self.settingsSeenKey)
        let url = DaysOffFile.url()
        let file = DaysOffFile.load(at: url)
        daysOffURL = url
        daysOffFile = file
        state = UsageViewState.initial.repaced(saved, timeZone: .autoupdatingCurrent, fileDaysOff: file.ranges)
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
                await refresh()
                // The suspending clock stops during sleep, so the wake observer's delay decides the first poll after a wake.
                let sleep = Polling.sleepInterval(now: Date(), nextCheck: backoff.nextCheck)
                try? await Task.sleep(for: .seconds(sleep), clock: .suspending)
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

    /// `.explicit` is the Refresh button; it is the only trigger that may read the Keychain again after a denial.
    /// Automatic triggers also wait out a rate-limit backoff.
    func refresh(_ trigger: ReadTrigger = .automatic) async {
        guard backoff.allows(trigger, now: Date()) else { return }
        guard !state.isFetching else { return }
        state.isFetching = true
        var result = await client.fetch(trigger)
        if case .failure(let problem) = result, problem.isNetwork {
            // The network is often still coming up (after a wake, say). Retry once before showing a banner.
            logger.info("network failure, retrying once")
            try? await Task.sleep(for: .seconds(Polling.networkRetry))
            result = await client.fetch(trigger)
        }
        let now = Date()
        switch result {
        case .success: backoff.recordSuccess(now: now)
        case .failure(.rateLimited(let retryAfter)):
            backoff.recordRateLimit(retryAfter: retryAfter, now: now)
            let wait = retryAfter.map { "\(Int($0)) s" } ?? "none"
            logger.info("rate limited (429): retry-after \(wait, privacy: .public), \(self.backoff.consecutive, privacy: .public) in a row, next check \(self.backoff.nextCheck?.description ?? "-", privacy: .public)")
        default: break
        }
        // Only a 429 puts a next check in the footer; the spacing after a success still gates polling.
        state = state.applying(result, at: now, nextCheck: backoff.isLimited ? backoff.nextCheck : nil)
        clock = now
        switch result {
        case .success:
            let allowed = await notifier?.isAuthorized() ?? false
            let alerts = ledger.evaluate(state.rows, now: now, notificationsAllowed: allowed)
            if let data = try? JSONEncoder().encode(ledger) {
                UserDefaults.standard.set(data, forKey: Self.ledgerKey)
            }
            for alert in alerts {
                await notifier?.post(alert, now: now)
            }
        case .failure(let problem):
            logger.error("poll failed: \(String(describing: problem), privacy: .public)")
        }
    }

    func refreshIfOlder(than seconds: TimeInterval) {
        if let fetchedAt = state.fetchedAt, Date().timeIntervalSince(fetchedAt) <= seconds { return }
        Task { await refresh() }
    }
}

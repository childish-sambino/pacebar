import AppKit
import PacebarCore
import SwiftUI
@preconcurrency import UserNotifications

@main
@MainActor
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        // Claude Code runs this as its status line command, so it comes before the second-copy exit below.
        // Nothing on this path touches NSApp or notifications.
        if args.contains("--statusline") {
            // A closed pipe must not kill the process, and the legacy write(_:) raises on EPIPE, so output uses the throwing write.
            signal(SIGPIPE, SIG_IGN)
            let input = (try? FileHandle.standardInput.readToEnd()) ?? Data()
            let line = StatusLineFeed.run(input: input, fileURL: StatusLineFeed.url(), now: Date())
            if !line.isEmpty { try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) }
            exit(0)
        }
        if let flag = args.firstIndex(of: "--snapshot") {
            guard args.indices.contains(flag + 1) else {
                FileHandle.standardError.write(Data("usage: Pacebar --snapshot <dir>\n".utf8))
                exit(2)
            }
            exit(Snapshot.write(to: URL(fileURLWithPath: args[flag + 1], isDirectory: true)) ? 0 : 1)
        }
        // A second copy (a manual launch while the LaunchAgent copy runs) would double every notification.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
            exit(0)
        }
        PacebarApp.main()
    }
}

struct PacebarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: delegate.store)
        } label: {
            MenuBarLabel(store: delegate.store)
        }
        .menuBarExtraStyle(.window)
        Settings {
            SettingsView(store: delegate.store)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let store = UsageStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keeps `swift run` dev runs out of the Dock; the bundle's LSUIElement covers the installed app.
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }
        store.start()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

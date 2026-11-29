import AppKit
import PacebarCore
import SwiftUI

private let snapshotTimeZone = TimeZone(identifier: "America/Chicago")!
private let snapshotLocale = Locale(identifier: "en_US")

struct SnapshotScene: View {
    let scenario: Fixtures.Scenario
    let scheme: ColorScheme

    var body: some View {
        let state = Fixtures.state(scenario, locale: snapshotLocale)
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Spacer()
                RenderedLabel(model: state.label(now: Fixtures.now), scheme: scheme)
                    .padding(.trailing, 10)
            }
            .frame(height: 24)
            .background(Palette.menuBar(scheme))

            PopoverView(
                state: state, now: Fixtures.now, timeZone: snapshotTimeZone, locale: snapshotLocale,
                liveControls: false, backdrop: Palette.popover(scheme), onRefresh: {}, onQuit: {}
            )
            .background(Palette.popover(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
            .padding(.trailing, 8)
            .padding(.bottom, 12)
        }
        .frame(width: 340)
        .background(Palette.desktop(scheme))
        .environment(\.colorScheme, scheme)
    }
}

/// The label exactly as the live app draws it: the NSImage from `LabelImage.render`, shown
/// at its own point size. A template image takes the menu bar's text color, which
/// white-on-dark and black-on-light stands in for.
struct RenderedLabel: View {
    let model: LabelModel
    let scheme: ColorScheme

    var body: some View {
        let image = LabelImage.render(model, scheme: scheme)
        Image(nsImage: image)
            .renderingMode(image.isTemplate ? .template : .original)
            .foregroundStyle(scheme == .dark ? Color.white : Color.black)
    }
}

/// Every label over a busy gradient, standing in for a translucent menu bar over a wallpaper.
struct LabelSheet: View {
    let scheme: ColorScheme

    private var gradient: LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color(red: 0.05, green: 0.1, blue: 0.3), Color(red: 0.55, green: 0.15, blue: 0.35), Color(red: 0.95, green: 0.55, blue: 0.2)], startPoint: .leading, endPoint: .trailing)
            : LinearGradient(colors: [Color(red: 0.75, green: 0.9, blue: 1), Color(red: 1, green: 0.85, blue: 0.55), Color(red: 0.95, green: 0.45, blue: 0.4)], startPoint: .leading, endPoint: .trailing)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Fixtures.Scenario.allCases, id: \.self) { scenario in
                HStack {
                    Text(scenario.rawValue).font(.caption).foregroundStyle(scheme == .dark ? Color.white : Color.black)
                    Spacer()
                    RenderedLabel(
                        model: Fixtures.state(scenario, locale: snapshotLocale).label(now: Fixtures.now),
                        scheme: scheme
                    )
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(gradient)
            }
        }
        .frame(width: 300)
        .environment(\.colorScheme, scheme)
    }
}

@MainActor
enum Snapshot {
    static func write(to dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("couldn't create \(dir.path): \(error.localizedDescription)\n".utf8))
            return false
        }
        var ok = true
        func save<V: View>(_ view: V, as name: String) {
            let url = dir.appendingPathComponent(name)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let cgImage = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]),
                  (try? png.write(to: url)) != nil
            else {
                FileHandle.standardError.write(Data("failed to write \(url.path)\n".utf8))
                ok = false
                return
            }
            print(url.path)
        }
        for scenario in Fixtures.Scenario.allCases {
            for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
                save(SnapshotScene(scenario: scenario, scheme: scheme), as: "\(scenario.rawValue)-\(name).png")
            }
        }
        for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
            save(LabelSheet(scheme: scheme), as: "labels-on-wallpaper-\(name).png")
        }
        return ok
    }
}

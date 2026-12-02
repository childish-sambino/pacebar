import PacebarCore
import SwiftUI

/// What the Settings "Claude Code status line" section shows, and what its buttons do.
struct StatusLineSectionModel {
    let presentation: StatusLinePresentation
    let onAction: (StatusLinePresentation.Action) -> Void
}

/// A status dot and a title over a subtitle, with the buttons at the trailing edge, like a row in System
/// Settings' Network pane. The title carries the state in words, so the dot's color isn't the only signal.
struct StatusLineSection: View {
    let model: StatusLineSectionModel

    private var presentation: StatusLinePresentation { model.presentation }

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    ForEach(presentation.actions, id: \.self) { button($0) }
                }
            } label: {
                HStack(spacing: 8) {
                    indicator
                    VStack(alignment: .leading, spacing: 2) {
                        Text(presentation.title)
                        if let subtitle = presentation.subtitle {
                            Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Claude Code status line")
        } footer: {
            footer
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch presentation.indicator {
        case .receiving:
            Circle().fill(Palette.receiving).frame(width: 8, height: 8).accessibilityLabel("Receiving usage")
        case .idle:
            Circle().fill(.tertiary).frame(width: 8, height: 8).accessibilityLabel("Not receiving usage")
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).accessibilityLabel("Needs attention")
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private func button(_ action: StatusLinePresentation.Action) -> some View {
        switch action {
        case .install:
            Button("Install") { model.onAction(.install) }
                .help(presentation.installHelp ?? "")
        case .update:
            // The prominent button is the one that fixes the row.
            Button("Update") { model.onAction(.update) }
                .buttonStyle(.borderedProminent)
                .help(presentation.installHelp ?? "")
        case .remove:
            Button("Remove") { model.onAction(.remove) }
                .help("Restores the status line that was there before Pacebar, or removes Pacebar's if there was none")
        case .openSettings:
            Button("Open settings.json") { model.onAction(.openSettings) }
        case .copyCommand:
            Button("Copy Command") { model.onAction(.copyCommand) }
                .help("Copies the statusLine entry, to add to settings.json yourself")
        }
    }

    private func footerText(_ text: Text) -> some View {
        text.font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let failure = presentation.failure {
                Label {
                    footerText(Text(failure))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .lineLimit(3).truncationMode(.tail)
            }
            ForEach(presentation.footer, id: \.self) { footerText(Text($0)).lineLimit(3) }
            if let location = presentation.location {
                footerText(Text(location)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }
}

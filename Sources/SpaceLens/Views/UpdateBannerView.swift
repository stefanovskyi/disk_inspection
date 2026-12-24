import SwiftUI

/// The update notice that floats over the top of the page area. It never moves the content below it.
struct UpdateBannerView: View {
    @Environment(\.colorScheme) private var colorScheme
    let store: AppUpdateStore
    let banner: UpdateBanner

    var body: some View {
        let theme = SpaceTheme(colorScheme: colorScheme)
        let tint = banner.isWarning ? theme.warning : theme.accent

        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                Text(banner.message(remindsAboutFullDiskAccess: store.remindsAboutFullDiskAccess))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The text takes all room the buttons leave, so it wraps only when it must.
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)

            actions(theme: theme)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        // Fits the page area at the minimum window width, with the update text on one line.
        .frame(maxWidth: 760)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.4), lineWidth: 1)
        }
        .shadow(color: theme.shadow.opacity(0.28), radius: 16, y: 8)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Software update")
    }

    private var symbolName: String {
        switch banner {
        case .askAboutAutomaticChecks: "arrow.triangle.2.circlepath.circle.fill"
        case .available: "arrow.down.circle.fill"
        case .upToDate: "checkmark.circle.fill"
        case .checkFailed: "exclamationmark.triangle.fill"
        }
    }

    @ViewBuilder
    private func actions(theme: SpaceTheme) -> some View {
        HStack(spacing: 8) {
            switch banner {
            case .askAboutAutomaticChecks:
                Button("Not Now") { store.declineAutomaticChecks() }
                    .buttonStyle(.bordered)
                    .hoverFeedback(.control)
                    .help("Don't check automatically. You can still use Check for Updates… in the SpaceLens menu.")
                Button("Check Automatically") { store.allowAutomaticChecks() }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .hoverFeedback(.control)
                    .help("Check GitHub for a newer SpaceLens once a day")

            case let .available(release, _):
                let skipHelp = "Don't show SpaceLens \(release.version.description) again. "
                    + "A newer version will still be offered."
                let downloadHelp = release.downloadURL == nil
                    ? "Open the release page on GitHub"
                    : "Download the disk image in your browser"
                Button("Skip This Version") { store.skipOfferedVersion() }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondaryText)
                    .hoverFeedback(.control)
                    .help(skipHelp)
                Button("What's New") { store.openReleaseNotes() }
                    .buttonStyle(.bordered)
                    .hoverFeedback(.control)
                    .help("Open the release notes and install steps on GitHub")
                Button("Download") { store.download() }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .hoverFeedback(.control)
                    .help(downloadHelp)
                dismissButton(theme: theme, help: "Hide until the next daily check")

            case .upToDate:
                dismissButton(theme: theme, help: "Hide")

            case .checkFailed:
                Button("Try Again") { store.checkNow() }
                    .buttonStyle(.bordered)
                    .hoverFeedback(.control)
                    .disabled(store.isChecking)
                dismissButton(theme: theme, help: "Hide")
            }
        }
        .fixedSize()
    }

    private func dismissButton(theme: SpaceTheme, help: String) -> some View {
        Button {
            store.dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.secondaryText)
        .hoverFeedback(.control)
        .help(help)
        .accessibilityLabel("Dismiss update notice")
    }
}

import AppKit
import KeyGlowCore
import SwiftUI

struct UpdateRow: View {
    let updater: Updater

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(message)
                .foregroundStyle(.secondary)
            Spacer()
            button.controlSize(.small)
        }
        .font(.callout)
    }

    private var message: String {
        switch updater.status {
        case .idle, .available: "Version \(updater.currentVersion)"
        case .checking: "Checking…"
        case .checkFailed: "Couldn't reach GitHub"
        case .upToDate: "\(updater.currentVersion) is the latest"
        case .installing: "Updating…"
        case .installFailed: "Couldn't update"
        }
    }

    @ViewBuilder private var button: some View {
        switch updater.status {
        case .idle, .checking, .checkFailed, .upToDate:
            Button("Check for Updates") { Task { await updater.check() } }
                .disabled(updater.status == .checking)
                .hoverHint("Asks GitHub whether there is a newer version of KeyGlow.")
        case .available(let release):
            Button("Update to \(release.version)") { install(release) }
                .buttonStyle(.borderedProminent)
                .hoverHint("Downloads the new version, then closes KeyGlow and opens it again.")
        case .installing:
            ProgressView()
        case .installFailed:
            Button("Open Download Page") { NSWorkspace.shared.open(Release.page) }
                .hoverHint("Opens the latest version on GitHub, to install it by hand.")
        }
    }

    private func install(_ release: Release) {
        Task {
            guard await updater.install(release) else { return }
            updater.reopenAfterQuitting()
            NSApp.terminate(nil)
        }
    }
}

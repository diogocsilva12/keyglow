import ServiceManagement
import SwiftUI

/// macOS owns this setting, and people can also change it in System Settings.
/// It is therefore read back from macOS rather than stored by the app.
struct OpenAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var didFail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Open at login", isOn: Binding(get: { status == .enabled }, set: { setEnabled($0) }))
                .toggleStyle(.checkbox)
                .hoverHint("Starts KeyGlow by itself when you log in to your Mac.")
            if didFail {
                Text("macOS refused the change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { status = SMAppService.mainApp.status }
    }

    private func setEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            try enabled ? service.register() : service.unregister()
            didFail = false
        } catch {
            didFail = service.status != .requiresApproval
        }
        status = service.status
        // Once someone turns the item off in System Settings, only they can turn it back on there.
        if enabled, status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

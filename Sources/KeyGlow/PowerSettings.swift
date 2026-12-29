import KeyGlowCore
import SwiftUI

struct PowerSettings: View {
    @Bindable var controller: LightingController

    private static let idleLimits: [(label: String, seconds: Double?)] = [
        ("Never", nil), ("10 sec", 10), ("30 sec", 30), ("1 min", 60),
        ("2 min", 120), ("5 min", 300), ("10 min", 600), ("30 min", 1_800),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Off when not in use")
                Spacer()
                Picker("Off when not in use", selection: $controller.idleLimit) {
                    ForEach(Self.idleLimits, id: \.label) { Text($0.label).tag($0.seconds) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .hoverHint("Turns the light off after this long without using the keyboard, trackpad or mouse. Using any of them brings it back.")
            Toggle("Dim on low battery", isOn: $controller.dimsOnLowBattery)
                .toggleStyle(.checkbox)
                .hoverHint("Uses a quarter of the light while the battery is at 20% or less and not charging.")
        }
    }
}

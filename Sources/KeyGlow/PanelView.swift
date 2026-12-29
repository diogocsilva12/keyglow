import AppKit
import KeyGlowCore
import SwiftUI

struct PanelView: View {
    @Bindable var controller: LightingController
    let updater: Updater

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            VStack(spacing: 16) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Effect.allCases, content: tile)
                }
                if controller.isOn, controller.effect.followsMusic, !controller.hasHeardMusic {
                    NoMusicHint()
                }
                if controller.effect.isTimer {
                    FocusSession(controller: controller)
                }
                sliders
                Toggle("Never fully dark", isOn: $controller.staysFaintlyLit)
                    .toggleStyle(.checkbox)
                    .hoverHint("Keeps a faint glow when Breathing, Wave, Heartbeat or Blink would go dark, so you can still see the keys.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!controller.isOn)
            .opacity(controller.isOn ? 1 : 0.4)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                PowerSettings(controller: controller)
                HStack(alignment: .firstTextBaseline) {
                    OpenAtLoginToggle()
                    Spacer()
                    QuitButton()
                }
                UpdateRow(updater: updater)
            }
        }
        .padding(16)
        .frame(width: 300)
        .showsHoverHints()
        .onAppear { controller.panelDidOpen() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Keyboard light").font(.headline)
                Text(controller.isOn ? "Controlled by KeyGlow" : "Controlled by macOS")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Control the keyboard light", isOn: $controller.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .hoverHint("Turn this off to give the keyboard light back to macOS.")
        }
    }

    private func tile(_ effect: Effect) -> some View {
        EffectTile(effect: effect, isSelected: controller.effect == effect) {
            controller.effect = effect
        }
        .hoverHint(effect.explanation)
    }

    private var sliders: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("Intensity")
                Slider(value: $controller.intensity, in: 0...1) { Text("Intensity") }
                    .labelsHidden()
                value(controller.intensity.formatted(.percent.precision(.fractionLength(0))))
            }
            if controller.effect.isTimer {
                GridRow {
                    Text("Length")
                    Slider(value: focusLength, in: LightingController.focusRange) { Text("Length") }
                        .labelsHidden()
                    value("\(Int(controller.focusMinutes)) min")
                }
            } else {
                GridRow {
                    Text("Speed")
                    Slider(value: $controller.speed, in: LightingController.speedRange) { Text("Speed") }
                        .labelsHidden()
                    value(controller.speed.formatted(.number.precision(.fractionLength(1))) + "×")
                }
                .disabled(!controller.effect.hasSpeed)
                .opacity(controller.effect.hasSpeed ? 1 : 0.4)
            }
        }
    }

    /// In steps of five minutes. The slider's own steps would draw a tick mark for each.
    private var focusLength: Binding<Double> {
        Binding { controller.focusMinutes } set: { controller.focusMinutes = ($0 / 5).rounded() * 5 }
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: 46, alignment: .trailing)
    }
}

private extension Effect {
    var hasSpeed: Bool { isAnimated && !followsMusic }

    var explanation: String {
        switch self {
        case .steady: "Stays at one brightness."
        case .breathing: "Fades slowly in and out."
        case .wave: "Swells quickly and recedes slowly, like the sea."
        case .heartbeat: "Beats twice, then rests."
        case .candle: "Flickers softly, like a flame."
        case .blink: "Switches on and off."
        case .keyPulse: "Lights up on each key press, then fades to a dim glow."
        case .music: "Moves with whatever your Mac is playing, in any app."
        case .focus: "A timer you can feel: the light fades slowly while you work, then pulses when time is up."
        }
    }
}

private struct EffectTile: View {
    let effect: Effect
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                EffectCurve(effect: effect)
                    .stroke(isSelected ? Color.accentColor : .secondary,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(height: 24)
                Text(effect.rawValue.capitalized)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Plots the effect's real brightness curve. Every tile covers the same time span, so tempos compare.
private struct EffectCurve: Shape {
    let effect: Effect

    private static let seconds = 5.0
    /// Example key presses, to show how a triggered effect responds to typing.
    private static let samplePresses = [0.4, 1.9, 2.3, 2.6, 4.1]

    func path(in rect: CGRect) -> Path {
        let steps = Int(rect.width * 2)
        guard steps > 0 else { return Path() }
        return Path { path in
            path.addLines((0...steps).map { step in
                let fraction = Double(step) / Double(steps)
                return CGPoint(x: rect.minX + rect.width * fraction,
                               y: rect.maxY - rect.height * level(at: fraction * Self.seconds))
            })
        }
    }

    private func level(at time: Double) -> Double {
        guard effect.isTriggeredByKeys else { return effect.level(at: time) }
        let lastPress = Self.samplePresses.last { $0 <= time } ?? -.infinity
        return effect.level(at: time - lastPress)
    }
}

private struct FocusSession: View {
    let controller: LightingController

    private var isOver: Bool { controller.focusSecondsLeft == 0 }

    var body: some View {
        HStack {
            Text(isOver ? "Time's up" : countdown)
                .font(.title3.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(controller.isFocusPaused ? .secondary : .primary)
            Spacer()
            if !isOver {
                Button(controller.isFocusPaused ? "Continue" : "Pause") { controller.isFocusPaused.toggle() }
                    .hoverHint(controller.isFocusPaused
                        ? "Goes on from where you stopped." : "Stops the clock and holds the light where it is.")
            }
            Button("Start Again") { controller.restart() }
                .hoverHint("Starts a new session of the full length.")
        }
        .controlSize(.small)
    }

    private var countdown: String {
        Duration.seconds(controller.focusSecondsLeft).formatted(.time(pattern: .minuteSecond))
    }
}

/// Shown until the first sound arrives. macOS does not tell the app whether it was refused.
private struct NoMusicHint: View {
    private static let settings = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No music heard yet").font(.callout.weight(.medium))
            Text("Play something in any app. If the light still doesn't react, allow KeyGlow under System Audio Recording.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Privacy Settings") { NSWorkspace.shared.open(Self.settings) }
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UnsupportedView: View {
    let updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Can't control this keyboard").font(.headline)
            Text("KeyGlow found no built-in keyboard light, or this version of macOS changed how it is controlled.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // A newer version may support this macOS.
            UpdateRow(updater: updater)
            QuitButton()
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .showsHoverHints()
    }
}

private struct QuitButton: View {
    var body: some View {
        Button("Quit KeyGlow") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
            .hoverHint("Closes KeyGlow and gives the keyboard light back to macOS.")
    }
}

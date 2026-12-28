import SwiftUI

extension View {
    /// Explains this control in a small box once the pointer has rested on it for two seconds.
    /// The system's own tooltips can't be used, because after the first one they appear at once.
    func hoverHint(_ text: String) -> some View { modifier(HoverHint(text: text)) }

    /// Shows the hints of the controls inside this view. The boxes stay within its bounds.
    func showsHoverHints() -> some View {
        overlayPreferenceValue(ActiveHint.self) { hint in
            GeometryReader { panel in
                if let hint { HintBox(text: hint.text, control: panel[hint.bounds], panel: panel.size) }
            }
        }
    }
}

private struct Hint {
    let text: String
    let bounds: Anchor<CGRect>
}

private struct ActiveHint: PreferenceKey {
    static var defaultValue: Hint? { nil }
    static func reduce(value: inout Hint?, nextValue: () -> Hint?) { value = value ?? nextValue() }
}

private struct HoverHint: ViewModifier {
    let text: String
    @State private var isHovered = false
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .onHover { isHovered = $0 }
            .task(id: isHovered) {
                isShown = false
                guard isHovered, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                isShown = true
            }
            .anchorPreference(key: ActiveHint.self, value: .bounds) { bounds in
                isShown ? Hint(text: text, bounds: bounds) : nil
            }
            .accessibilityHint(text)
    }
}

private struct HintBox: View {
    let text: String
    let control: CGRect
    let panel: CGSize

    private static let width = 210.0
    private static let gap = 6.0

    var body: some View {
        // Below the control, or above it near the bottom of the panel.
        let isAbove = control.midY > panel.height * 0.6
        Text(text)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: Self.width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.15)))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            .frame(height: isAbove ? max(control.minY - Self.gap, 0) : nil, alignment: .bottom)
            .offset(x: min(max(control.midX - Self.width / 2, 8), panel.width - Self.width - 8),
                    y: isAbove ? 0 : control.maxY + Self.gap)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

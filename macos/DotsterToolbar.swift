import SwiftUI

struct DotsterBarButton: View {
    enum Style { case standard, refresh, compact }

    let title: String
    let icon: LucideIcon
    let style: Style
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0

    init(_ title: String, _ icon: LucideIcon, style: Style = .standard, selected: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.style = style
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button {
            if style == .refresh && !reduceMotion {
                withAnimation(.easeOut(duration: 0.42)) { turns += 1 }
            }
            action()
        } label: {
            icon.rotationEffect(.degrees(Double(turns) * 360))
        }
        .buttonStyle(BarStyle(title: title, style: style, selected: selected))
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private struct BarStyle: ButtonStyle {
        let title: String
        let style: Style
        let selected: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.modifier(IconFeedback(title: title, style: style,
                selected: selected, pressed: configuration.isPressed))
        }
    }
}

private struct IconFeedback: ViewModifier {
    let title: String
    var style: DotsterBarButton.Style?
    var selected = false
    var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activity
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var dismissed = false

    func body(content: Content) -> some View {
        let over = hovering && activity != .inactive && enabled
        let side: CGFloat? = style == nil ? nil : (style == .compact ? 25 : 31)
        let spring: Animation? = reduceMotion ? nil : .spring(duration: 0.23, bounce: 0.18)
        content
            .foregroundStyle(selected || over || style == nil ? studioAccent : studioInk)
            .scaleEffect(reduceMotion || style == nil ? 1 : pressed ? 0.86 : over ? 1.12 : 1)
            .frame(width: side, height: side)
            .overlay(alignment: .bottom) {
                Capsule().fill(studioAccent).frame(width: selected ? 11 : 0, height: 2)
                    .padding(.bottom, 2).opacity(selected ? 1 : 0)
            }
            .animation(spring, value: over)
            .animation(spring, value: selected)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if !inside { dismissed = false }
            }
            .onChange(of: pressed) { _, down in
                if down && hovering { dismissed = true }
            }
            .anchorPreference(key: HintKey.self, value: .bounds) { bounds in
                over && !pressed && !dismissed ? Hint(title: title, bounds: bounds) : nil
            }
    }
}

private struct Hint {
    let title: String
    let bounds: Anchor<CGRect>
}

private struct HintKey: PreferenceKey {
    static let defaultValue: Hint? = nil
    static func reduce(value: inout Hint?, nextValue: () -> Hint?) {
        if let next = nextValue() { value = next }
    }
}

extension View {
    func dotsterHint(_ title: String) -> some View {
        modifier(IconFeedback(title: title)).accessibilityLabel(Text(title))
    }

    // One non-interactive overlay per window, outside scroll views and clipped calendar content.
    func dotsterHintLayer() -> some View {
        overlayPreferenceValue(HintKey.self) { hint in
            HintLayer(hint: hint)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct HintLayer: View {
    let hint: Hint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false

    var body: some View {
        GeometryReader { proxy in
            if ready, let hint {
                let target = proxy[hint.bounds]
                let bubble = HintBubble(anchorX: target.midX, containerWidth: proxy.size.width)
                Text(hint.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.bottom, 8).padding(.top, 14)
                    .background {
                        bubble.fill(studioSurface)
                            .overlay(bubble.stroke(.white.opacity(0.21), lineWidth: 0.8))
                            .shadow(color: .black.opacity(0.40), radius: 9, y: 4)
                    }
                    .visualEffect { view, geometry in
                        view.offset(x: bubble.left(for: geometry.size.width), y: target.maxY + 5)
                    }
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : -3)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: ready && hint != nil)
        .task(id: hint?.title) {
            // Keep the delay only for the first icon when sweeping along the bar.
            let entering = hint != nil
            guard entering != ready else { return }
            do {
                try await Task.sleep(for: .milliseconds(entering ? 100 : 150))
                try Task.checkCancellation()
                ready = entering
            } catch { return }
        }
    }
}

// Clamp the panel, not the pointer: it always points back to the hovered icon.
private struct HintBubble: Shape {
    let anchorX: CGFloat
    let containerWidth: CGFloat

    func left(for width: CGFloat) -> CGFloat {
        min(max(10, anchorX - width / 2), containerWidth - width - 10).rounded()
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r: CGFloat = 9, top: CGFloat = 6
        let x = min(max(r + 6, anchorX - left(for: w)), w - r - 6)
        var path = Path()
        path.move(to: CGPoint(x: r, y: top))
        path.addLine(to: CGPoint(x: x - 6, y: top))
        path.addCurve(to: CGPoint(x: x + 6, y: top),
                      control1: CGPoint(x: x + 1, y: -1), control2: CGPoint(x: x - 1, y: -1))
        path.addArc(tangent1End: CGPoint(x: w, y: top), tangent2End: CGPoint(x: w, y: h), radius: r)
        path.addArc(tangent1End: CGPoint(x: w, y: h), tangent2End: CGPoint(x: 0, y: h), radius: r)
        path.addArc(tangent1End: CGPoint(x: 0, y: h), tangent2End: CGPoint(x: 0, y: top), radius: r)
        path.addArc(tangent1End: CGPoint(x: 0, y: top), tangent2End: CGPoint(x: w, y: top), radius: r)
        path.closeSubpath()
        return path
    }
}

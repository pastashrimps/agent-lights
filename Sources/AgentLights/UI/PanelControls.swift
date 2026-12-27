import SwiftUI

struct Wave: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let points: [(CGFloat, CGFloat)] = [
            (0, 0.53), (0.22, 0.53), (0.37, 0.08), (0.56, 0.93), (0.72, 0.36), (0.81, 0.53), (1, 0.53),
        ]
        for (i, pair) in points.enumerated() {
            let v = CGPoint(x: rect.minX + rect.width * pair.0, y: rect.minY + rect.height * pair.1)
            if i == 0 { p.move(to: v) } else { p.addLine(to: v) }
        }
        return p
    }
}

private final class GrabArea: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
struct Handle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { GrabArea() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct Light: View {
    let activity: Activity
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewFlag private var on = false
    var body: some View {
        ZStack {
            if activity == .working {
                Circle().fill(activity.color.opacity(on ? 0.19 : 0.07))
                    .frame(width: 14, height: 14).scaleEffect(on ? 1.05 : 0.72)
                    .onAppear {
                        if !reduced {
                            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                                on = true
                            }
                        }
                    }
            }
            Circle().fill(activity.color.opacity(activity == .idle ? 0.65 : 1))
                .frame(width: 7, height: 7)
                .shadow(color: activity.live ? activity.color.opacity(0.48) : .clear, radius: 3)
        }.frame(width: 12, height: 14)
    }
}

struct PanelButton: View {
    let symbol: String
    let title: String
    var selected = false
    var size = 12.0
    let run: () -> Void
    @ViewFlag private var over = false

    var body: some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(selected ? Ink.mint : over ? Ink.text : Ink.soft)
                .frame(width: 24, height: 24)
                .background(over ? Color.white.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(title).accessibilityLabel(title)
    }
}

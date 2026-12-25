import SwiftUI
import AppKit

extension Color {
    static let horiAccent = Color(red: 0.93, green: 0.22, blue: 0.17)
    static let horiAccentSoft = Color(red: 0.93, green: 0.22, blue: 0.17).opacity(0.14)
    // Text-safe accent and white-label fill (WCAG AA in light and dark).
    static let horiAccentInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 1.0, green: 0.42, blue: 0.37, alpha: 1)       // #ff6b5e
            : NSColor(red: 0.776, green: 0.165, blue: 0.122, alpha: 1)   // #c62a1f
    })
    static let horiAccentFill = Color(red: 0.776, green: 0.165, blue: 0.122)
    static let horiGreen = Color(red: 0.22, green: 0.78, blue: 0.42)
    // Green and amber as text: darker in light mode, bright in dark mode.
    static let horiGreenInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.22, green: 0.78, blue: 0.42, alpha: 1)
            : NSColor(red: 31.0 / 255.0, green: 122.0 / 255.0, blue: 61.0 / 255.0, alpha: 1)  // #1f7a3d
    })
    static let horiAmber = Color(red: 0.98, green: 0.66, blue: 0.16)
    static let horiAmberInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.98, green: 0.66, blue: 0.16, alpha: 1)
            : NSColor(red: 138.0 / 255.0, green: 82.0 / 255.0, blue: 0.0, alpha: 1)  // #8a5200
    })
    static let horiBlue = Color(red: 0.30, green: 0.56, blue: 0.98)
}

struct CardView<Content: View>: View {
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

struct CardTitle: View {
    let text: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.horiAccentInk)
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
        }
    }
}

struct PillLabel: View {
    let text: String
    var color: Color = .horiAccentInk

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct LiveDot: View {
    let active: Bool
    var color: Color = .horiAccent

    var body: some View {
        Circle()
            .fill(active ? color : Color.primary.opacity(0.16))
            .frame(width: 9, height: 9)
            .animation(.easeOut(duration: 0.2), value: active)
    }
}

/// Draggable region for the hidden-title-bar window.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Horizontal steering gauge: -1 = full left, +1 = full right.
struct SteeringGauge: View {
    let outputNorm: Double
    let rangeDeg: Int
    var showScale: Bool = true

    private func clamp(_ v: Double) -> Double { max(-1, min(1, v)) }

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { geo in
                let w = geo.size.width
                let inset: CGFloat = 14
                let usable = max(w - inset * 2, 1)
                let center = w / 2
                let x = center + CGFloat(clamp(outputNorm)) * usable / 2
                let halfHeight = geo.size.height / 2

                ZStack {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: w, height: 10)

                    Rectangle()
                        .fill(Color.primary.opacity(0.22))
                        .frame(width: 2, height: 20)
                        .position(x: center, y: halfHeight)

                    Capsule()
                        .fill(
                            LinearGradient(colors: [Color.horiAccent.opacity(0.65), Color.horiAccent],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: max(abs(x - center), 0), height: 10)
                        .position(x: (x + center) / 2, y: halfHeight)

                    Circle()
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(Circle().strokeBorder(Color.horiAccent, lineWidth: 3))
                        .frame(width: 19, height: 19)
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .position(x: x, y: halfHeight)
                }
                .frame(width: w, height: geo.size.height)
                .animation(.easeOut(duration: 0.08), value: outputNorm)
            }
            .frame(height: 28)

            if showScale {
                HStack {
                    Text("-\(rangeDeg / 2)°")
                    Spacer()
                    Text("0°")
                    Spacer()
                    Text("+\(rangeDeg / 2)°")
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
        }
    }
}

/// Small live button/control chip used in the Test tab.
struct ControlChip: View {
    let control: Control
    let active: Bool
    let level: Double

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Color.horiAccentFill : Color.clear)
                    .frame(width: max(0, geo.size.width * CGFloat(min(1, max(0, level)))))
            }
            HStack(spacing: 5) {
                Text(control.shortTitle)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(active ? .white : .primary)
                Spacer(minLength: 0)
                if control.isPedal {
                    Text("\(Int((level * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(active ? .white.opacity(0.95) : .secondary)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 30)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(active ? Color.horiAccentFill : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.08), value: active)
        .animation(.easeOut(duration: 0.06), value: level)
    }
}

/// Rounded primary / secondary button styles.
struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = .horiAccentFill
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(color.opacity(isEnabled ? 1.0 : 0.35))
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.primary.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Minimal steering wheel: a full circle rim, one straight line across
/// (left to right) and one line going down from the center to the bottom.
/// No top spoke, no hub box, no buttons.
/// Matches the transparent app icon drawn by app/make_icon.swift.
struct WheelGlyph: View {
    var color: Color = .primary

    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height)
            let k = s / 1024
            let ox = (size.width - s) / 2
            let oy = (size.height - s) / 2
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * k, y: oy + y * k)
            }
            let stroke = 92 * k
            let shading = GraphicsContext.Shading.color(color)
            let style = StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round)

            // Rim: a full circle.
            let rim = Path(ellipseIn: CGRect(x: ox + (512 - 330) * k, y: oy + (512 - 330) * k,
                                             width: 660 * k, height: 660 * k))
            context.stroke(rim, with: shading, style: style)

            // One straight line across, left to right through the center.
            var across = Path()
            across.move(to: pt(512 - 330, 512))
            across.addLine(to: pt(512 + 330, 512))
            context.stroke(across, with: shading, style: style)

            // One straight line going down from the center to the bottom rim.
            var down = Path()
            down.move(to: pt(512, 512))
            down.addLine(to: pt(512, 512 + 330))
            context.stroke(down, with: shading, style: style)
        }
    }
}

/// Minimal steering wheel mark used in the sidebar and setup screen.
/// Transparent background; uses the primary label color so it stays visible
/// in light and dark mode.
struct WheelMark: View {
    var size: CGFloat = 68

    var body: some View {
        WheelGlyph(color: .primary)
            .frame(width: size, height: size)
    }
}

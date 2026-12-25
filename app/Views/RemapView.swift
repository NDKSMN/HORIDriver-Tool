import SwiftUI

struct RemapView: View {
    @EnvironmentObject var model: AppModel

    private let buttonControls: [Control] = Control.allCases.filter { !$0.isPedal }
    private let pedalControls: [Control] = Control.allCases.filter { $0.isPedal }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CardView {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.horiBlue)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("What each control does")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("The driver receives the wheel input, then sends the control you pick here to macOS. Press Save at the top right to keep your changes. Without saving, the change is only a live preview.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                CardView(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            CardTitle(text: "Buttons", icon: "dpad")
                            Spacer()
                            Text("\(buttonControls.count) controls")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 8)
                        Divider().opacity(0.5)
                        ForEach(Array(buttonControls.enumerated()), id: \.element.id) { index, control in
                            RemapRow(control: control)
                            if index < buttonControls.count - 1 {
                                Divider().opacity(0.4).padding(.leading, 58)
                            }
                        }
                    }
                }

                CardView(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            CardTitle(text: "Pedals", icon: "pedal.accelerator")
                            Spacer()
                            Text("Analog triggers")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 8)
                        Divider().opacity(0.5)
                        ForEach(Array(pedalControls.enumerated()), id: \.element.id) { index, control in
                            RemapRow(control: control)
                            if index < pedalControls.count - 1 {
                                Divider().opacity(0.4).padding(.leading, 58)
                            }
                        }
                    }
                }

                HStack {
                    Button {
                        model.resetAll()
                    } label: {
                        Label("Reset all to default", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.config.isDefault)
                    Spacer()
                    Text("Active remaps: \(model.config.changedRemapCount)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }
            .padding(22)
        }
    }
}

struct RemapRow: View {
    @EnvironmentObject var model: AppModel
    let control: Control

    private var destination: Int {
        model.config.destination(for: control)
    }

    private var isChanged: Bool { destination != control.rawValue }

    var body: some View {
        HStack(spacing: 12) {
            RemapBadge(control: control)

            VStack(alignment: .leading, spacing: 2) {
                Text(control.title)
                    .font(.system(size: 12.5, weight: .medium))
                RemapLiveCaption(control: control)
            }

            Spacer(minLength: 8)

            if isChanged {
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.horiAccentInk)
                    .transition(.opacity.combined(with: .scale))
            }

            Picker("", selection: Binding(
                get: { destination },
                set: { model.setRemap(source: control, destination: $0) }
            )) {
                ForEach(Control.allCases) { target in
                    Text(target.title).tag(target.rawValue)
                }
                Divider()
                Text("Nothing (disabled)").tag(Int(HORI_CONTROL_NONE))
            }
            .labelsHidden()
            .accessibilityLabel("Remap \(control.title)")
            .pickerStyle(.menu)
            .frame(width: 206)
            .controlSize(.regular)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .animation(.easeOut(duration: 0.15), value: isChanged)
    }

}

/// Only the small live badge redraws at the wheel poll rate (20 Hz).
private struct RemapBadge: View {
    @EnvironmentObject var liveStore: LiveStore
    let control: Control

    var body: some View {
        let active = liveStore.state.rawPressed(control)
        let level = liveStore.state.rawLevel(control)
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? Color.horiAccentFill : Color.primary.opacity(0.07))
            if control.isPedal && level > 0.02 && !active {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.horiAccent.opacity(0.35 * level))
            }
            Text(control.shortTitle)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(active ? .white : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 3)
        }
        .frame(width: 36, height: 28)
    }
}

/// Live state caption for one control; redraws with `RemapBadge` only.
private struct RemapLiveCaption: View {
    @EnvironmentObject var liveStore: LiveStore
    let control: Control

    var body: some View {
        let state = liveStore.state
        let active = state.rawPressed(control)
        Text(caption(state, active))
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(active ? Color.horiAccentInk : .secondary)
    }

    private func caption(_ state: HORIState, _ active: Bool) -> String {
        if control.isPedal {
            guard state.hasEverHadInput else { return "No data yet" }
            return "Input \(Int((state.rawLevel(control) * 100).rounded()))%"
        }
        guard state.hasEverHadInput else { return "No data yet" }
        return active ? "Pressed now" : "Released"
    }
}

import SwiftUI

struct SensitivityView: View {
    @EnvironmentObject var model: AppModel

    private var rangeBinding: Binding<Double> {
        Binding(
            get: { Double(model.config.rangeDeg) },
            set: { v in model.updateConfig { $0.rangeDeg = UInt16(clamping: Int(v.rounded())) } }
        )
    }

    private var sensitivityBinding: Binding<Double> {
        Binding(
            get: { Double(model.config.sensitivity) },
            set: { v in model.updateConfig { $0.sensitivity = UInt16(clamping: Int(v.rounded())) } }
        )
    }

    private var deadzoneBinding: Binding<Double> {
        Binding(
            get: { Double(model.config.deadzonePct10) / 10.0 },
            set: { v in model.updateConfig { $0.deadzonePct10 = UInt16(clamping: Int((v * 10).rounded())) } }
        )
    }

    private let presets: [Int] = [180, 270, 360, 540, 720, 900, 1080]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LiveSteeringCard()

                CardView {
                    VStack(alignment: .leading, spacing: 18) {
                        CardTitle(text: "Steering settings", icon: "slider.horizontal.3")

                        settingRow(
                            title: "Steering range",
                            value: "\(model.config.rangeDeg)°",
                            caption: "Lock-to-lock angle. A lower range reaches full lock with less wheel turn, so steering feels faster."
                        ) {
                            VStack(alignment: .leading, spacing: 9) {
                                Slider(value: rangeBinding, in: 90...1080, step: 15)
                                    .tint(Color.horiAccent)
                                    .accessibilityLabel("Steering range")
                                HStack(spacing: 6) {
                                    ForEach(presets, id: \.self) { deg in
                                        Button {
                                            model.updateConfig { $0.rangeDeg = UInt16(deg) }
                                        } label: {
                                            Text("\(deg)°")
                                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(Int(model.config.rangeDeg) == deg ? .white : .secondary)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(
                                                    Capsule().fill(Int(model.config.rangeDeg) == deg
                                                                   ? Color.horiAccentFill
                                                                   : Color.primary.opacity(0.06))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                        .animation(.easeOut(duration: 0.15), value: Int(model.config.rangeDeg) == deg)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }

                        Divider().opacity(0.5)

                        settingRow(
                            title: "Steering sensitivity",
                            value: "\(model.config.sensitivity)%",
                            caption: "Extra multiplier on top of the range. 100% is normal. Use it for a small fine tune."
                        ) {
                            Slider(value: sensitivityBinding, in: 50...200, step: 5)
                                .tint(Color.horiAccent)
                                .accessibilityLabel("Steering sensitivity")
                        }

                        Divider().opacity(0.5)

                        settingRow(
                            title: "Steering deadzone",
                            value: String(format: "%.1f%%", model.config.deadzonePercent),
                            caption: "Ignore small movements around the center. This stops drift at rest. Keep it low for precise steering."
                        ) {
                            Slider(value: deadzoneBinding, in: 0...20, step: 0.5)
                                .tint(Color.horiAccent)
                                .accessibilityLabel("Steering deadzone")
                        }
                    }
                }

                HStack {
                    Button {
                        model.resetSteering()
                    } label: {
                        Label("Reset steering settings", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Spacer()
                    Text("Fast steering in a game? Try 360° or 540° here, then Save.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }
            .padding(22)
        }
    }

    private func settingRow<Content: View>(title: String, value: String, caption: String,
                                           @ViewBuilder control: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                PillLabel(text: value)
            }
            control()
            Text(caption)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Live steering card in its own view, so only it redraws at the wheel poll
    /// rate (20 Hz) and the settings below stay still.
    private struct LiveSteeringCard: View {
        @EnvironmentObject var model: AppModel
        @EnvironmentObject var liveStore: LiveStore

        private var outputNorm: Double {
            let raw = Double(liveStore.state.outLX) / 32767.0
            return max(-1, min(1, raw))
        }

        private var angle: Double {
            outputNorm * Double(model.config.rangeDeg) / 2.0
        }

        var body: some View {
            CardView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        CardTitle(text: "Live steering", icon: "steeringwheel")
                        Spacer()
                        if !liveStore.state.hasRecentInput {
                            Text(liveStore.state.hasEverHadInput ? "No recent input" : "Waiting for wheel data…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.horiAmberInk)
                        } else {
                            HStack(spacing: 5) {
                                Circle().fill(Color.horiGreen).frame(width: 6, height: 6)
                                Text("Live").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }
                    }

                    SteeringGauge(outputNorm: outputNorm, rangeDeg: Int(model.config.rangeDeg))

                    HStack(spacing: 0) {
                        readout(title: "Steering angle", value: String(format: "%+.0f°", angle), accent: true)
                        Divider().frame(height: 34).opacity(0.5)
                        readout(title: "Output", value: String(format: "%+.0f%%", outputNorm * 100))
                        Divider().frame(height: 34).opacity(0.5)
                        readout(title: "Raw wheel input", value: "\(liveStore.state.rawSteer)")
                        Divider().frame(height: 34).opacity(0.5)
                        readout(title: "Lock to lock", value: "\(model.config.rangeDeg)°")
                    }
                }
            }
        }

        private func readout(title: String, value: String, accent: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent ? Color.horiAccentInk : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
        }
    }
}

import SwiftUI

struct TestView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var liveStore: LiveStore

    private var outputNorm: Double {
        max(-1, min(1, Double(liveStore.state.outLX) / 32767.0))
    }

    private var rawNorm: Double {
        max(-1, min(1, Double(liveStore.state.rawSteer) / 32767.0))
    }

    private var outputAngle: Double {
        outputNorm * Double(model.config.rangeDeg) / 2.0
    }

    private var span: Double {
        let left = Double(model.config.steerCenter) - Double(model.config.steerLeft)
        let right = Double(model.config.steerRight) - Double(model.config.steerCenter)
        return max(left, right, 1)
    }

    private var restDistance: Double {
        abs(Double(liveStore.state.rawSteer) - Double(model.config.steerCenter))
    }

    private var nearCenter: Bool { restDistance < span * 0.05 }

    // Locks need real wheel input: with no data rawSteer is 0 and a saved
    // center far from zero would otherwise enable a lock with a bogus value.
    private var canSetLeft: Bool {
        liveStore.state.hasEverHadInput &&
        Double(liveStore.state.rawSteer) < Double(model.config.steerCenter) - span * 0.10
    }

    private var canSetRight: Bool {
        liveStore.state.hasEverHadInput &&
        Double(liveStore.state.rawSteer) > Double(model.config.steerCenter) + span * 0.10
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 16) {
                        steeringCard
                        calibrationCard
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        buttonsCard
                        triggersCard
                        rawCard
                    }
                }
                .padding(.bottom, 8)
            }
            .padding(22)
        }
    }

    // MARK: Steering + drift

    private var steeringCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardTitle(text: "Steering test", icon: "steeringwheel")
                    Spacer()
                    if !liveStore.state.hasRecentInput {
                        Text("Waiting for wheel data…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.horiAmberInk)
                    }
                }

                SteeringGauge(outputNorm: outputNorm, rangeDeg: Int(model.config.rangeDeg), showScale: false)

                HStack(spacing: 0) {
                    stat("Output angle", String(format: "%+.0f°", outputAngle), accent: true)
                    Divider().frame(height: 30).opacity(0.5)
                    stat("Output", String(format: "%+.0f%%", outputNorm * 100))
                    Divider().frame(height: 30).opacity(0.5)
                    stat("Raw value", "\(liveStore.state.rawSteer)")
                }

                driftBanner
            }
        }
    }

    private var driftBanner: some View {
        let hasData = liveStore.state.hasRecentInput
        let drifting = hasData && nearCenter && abs(Int(liveStore.state.outLX)) > 400
        let resting = hasData && nearCenter && !drifting
        let color: Color = drifting ? .horiAmberInk : (resting ? .horiGreenInk : .horiBlue)
        let icon = drifting ? "exclamationmark.triangle.fill" : (resting ? "checkmark.circle.fill" : "arrow.left.and.right.circle.fill")
        let text: String
        if !liveStore.state.hasEverHadInput {
            text = "Turn the wheel to see live values."
        } else if !hasData {
            text = "No recent wheel data. Touch the wheel to check for drift."
        } else if drifting {
            text = "Drift detected: the wheel is near center but macOS still gets \(liveStore.state.outLX). Press Zero Center below to fix it."
        } else if resting {
            if liveStore.state.outLX == 0 {
                text = "No drift. The wheel rests at center and macOS gets zero."
            } else {
                text = "No drift. The wheel rests near center. macOS gets only \(liveStore.state.outLX)."
            }
        } else {
            text = "Wheel is turned. Let go of the wheel so it rests straight to check drift."
        }
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(color.opacity(0.28), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.2), value: driftBannerKey)
    }

    /// Stable state key for the banner animation.  `text` embeds live values
    /// that change every 50 ms, so animating on it retriggered constantly.
    private var driftBannerKey: String {
        let hasData = liveStore.state.hasRecentInput
        if !liveStore.state.hasEverHadInput { return "idle" }
        if !hasData { return "stale" }
        if nearCenter {
            if abs(Int(liveStore.state.outLX)) > 400 { return "drift" }
            return liveStore.state.outLX == 0 ? "rest0" : "rest"
        }
        return "turned"
    }

    // MARK: Calibration

    private var calibrationCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardTitle(text: "Calibration & drift fix", icon: "scope")
                    Spacer()
                    Button("Reset range") { model.resetCalibration() }
                        .buttonStyle(SecondaryButtonStyle())
                        .controlSize(.small)
                }

                Text("Calibrate once if the wheel pulls to one side or does not reach full lock. Raw value now: \(liveStore.state.rawSteer)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                calibrationStep(
                    number: 1,
                    title: "Let the wheel rest straight",
                    detail: liveStore.state.hasEverHadInput ? "Zeroes the center. This also fixes drift." : "Waiting for wheel input.",
                    buttonTitle: "Zero Center",
                    enabled: liveStore.state.hasEverHadInput,
                    action: { model.zeroCenter() }
                )
                calibrationStep(
                    number: 2,
                    title: "Turn the wheel fully left",
                    detail: !liveStore.state.hasEverHadInput ? "Waiting for wheel input." : (canSetLeft ? "At the left lock. Press to save this position." : "Turn further left until the button turns on."),
                    buttonTitle: "Set Left Lock",
                    enabled: canSetLeft,
                    action: { model.setLeftLock() }
                )
                calibrationStep(
                    number: 3,
                    title: "Turn the wheel fully right",
                    detail: !liveStore.state.hasEverHadInput ? "Waiting for wheel input." : (canSetRight ? "At the right lock. Press to save this position." : "Turn further right until the button turns on."),
                    buttonTitle: "Set Right Lock",
                    enabled: canSetRight,
                    action: { model.setRightLock() }
                )

                HStack(spacing: 14) {
                    calibrationValue("Left", "\(model.config.steerLeft)")
                    calibrationValue("Center", "\(model.config.steerCenter)")
                    calibrationValue("Right", "\(model.config.steerRight)")
                }
                .padding(.top, 2)
            }
        }
    }

    private func calibrationStep(number: Int, title: String, detail: String, buttonTitle: String,
                                 enabled: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.horiAccentFill.opacity(enabled ? 1 : 0.35)))
                .animation(.easeOut(duration: 0.15), value: enabled)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(buttonTitle, action: action)
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!enabled)
        }
    }

    private func calibrationValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Buttons / triggers / raw

    private var buttonsCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardTitle(text: "Buttons", icon: "dpad")
                    Spacer()
                    Text("Output to macOS")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                let columns = [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)]
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(Control.allCases.filter { !$0.isPedal }) { control in
                        ControlChip(control: control,
                                    active: liveStore.state.outputPressed(control),
                                    level: liveStore.state.outputLevel(control))
                    }
                }
                Text("Chips light up after remapping, so you see exactly what macOS receives.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var triggersCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(text: "Pedals", icon: "pedal.accelerator")
                ForEach([Control.brake, Control.gas]) { control in
                    HStack(spacing: 10) {
                        Text(control == .brake ? "Brake" : "Gas")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 42, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(Color.horiAccent)
                                    .frame(width: max(0, geo.size.width * CGFloat(liveStore.state.outputLevel(control))))
                            }
                        }
                        .frame(height: 9)
                        Text("\(Int((liveStore.state.outputLevel(control) * 100).rounded()))%")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var rawCard: some View {
        CardView {
            VStack(alignment: .leading, spacing: 9) {
                CardTitle(text: "Raw wheel data", icon: "waveform.path.ecg")
                HStack(spacing: 16) {
                    rawItem("GIP buttons", String(format: "0x%04X", liveStore.state.gipButtons))
                    rawItem("Gas raw", "\(liveStore.state.rawGas)")
                    rawItem("Brake raw", "\(liveStore.state.rawBrake)")
                }
                HStack(spacing: 16) {
                    rawItem("HID buttons", String(format: "0x%04X", liveStore.state.hidButtons))
                    rawItem("LT / RT", "\(liveStore.state.hidLT) / \(liveStore.state.hidRT)")
                    rawItem("Packets", "\(liveStore.state.inputPackets)")
                }
            }
        }
    }

    private func rawItem(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stat(_ title: String, _ value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accent ? Color.horiAccentInk : .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }
}

import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the main window quits the app, like the Rust edition.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct HORIDriverToolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.liveStore)
                .frame(minWidth: 980, minHeight: 660)
                .preferredColorScheme(nil)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) {
                Button("Save to Driver") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.isReady)
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            ZStack {
                if model.isReady {
                    MainView()
                        .transition(.opacity)
                } else {
                    SetupView()
                        .transition(.opacity.combined(with: .scale(scale: 1.012)))
                }
            }
            .animation(.easeOut(duration: 0.22), value: model.isReady)
        }
        .onAppear { model.start() }
        .alert("HORIDriver Tool", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

// MARK: - Main window (sidebar + tabs)

struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: 226)
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
            VStack(spacing: 0) {
                TopBarView()
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
                ZStack(alignment: .topLeading) {
                    content
                        .id(model.selectedTab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 4)),
                            removal: .opacity
                        ))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipped()
                .animation(.easeOut(duration: 0.18), value: model.selectedTab)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder
    private var content: some View {
        switch model.selectedTab {
        case .remap: RemapView()
        case .sensitivity: SensitivityView()
        case .test: TestView()
        case .logs: LogsView()
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the traffic-light buttons; dragging here moves the window.
            ZStack(alignment: .bottomLeading) {
                WindowDragArea()
                HStack(spacing: 9) {
                    WheelMark(size: 30)
                    VStack(alignment: .leading, spacing: -1) {
                        Text("HORIDriver")
                            .font(.system(size: 14, weight: .bold))
                        Text("Tool")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .frame(height: 78)

            VStack(spacing: 4) {
                ForEach(Tab.allCases) { tab in
                    SidebarTabButton(tab: tab, selected: model.selectedTab == tab) {
                        model.selectedTab = tab
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            Spacer()

            SidebarStatusCard()
                .padding(12)

            Text("HORIDriver Tool \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial)
    }
}

struct SidebarTabButton: View {
    let tab: Tab
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Color.horiAccentInk : .secondary)
                    .frame(width: 20)
                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if selected {
                    Circle()
                        .fill(Color.horiAccentInk)
                        .frame(width: 6, height: 6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.horiAccent.opacity(0.14) : (hovering ? Color.primary.opacity(0.06) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

struct SidebarStatusCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var liveStore: LiveStore

    private var connected: Bool { model.isReady && liveStore.state.active }
    private var modelName: String {
        let v = model.info?.model ?? ""
        return v.isEmpty ? "HORI Racing Wheel" : v
    }
    private var driverVersion: String {
        let v = model.info?.version ?? ""
        return v.isEmpty ? UpdateChecker.currentVersion : v
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle()
                    .fill(connected ? Color.horiGreen : Color.horiAmberInk)
                    .frame(width: 8, height: 8)
                    .animation(.easeOut(duration: 0.25), value: connected)
                Text(connected ? "Wheel connected" : "Wheel offline")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            Text(modelName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
                Text("Driver \(driverVersion)")
                Text("·")
                Text("Xbox 360 mode")
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct TopBarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedTab.title)
                    .font(.system(size: 20, weight: .bold))
                Text(model.selectedTab.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()

            if model.selectedTab == .logs {
                Button {
                    model.copyLogs()
                } label: {
                    Label(model.copyFlash ? "Copied" : "Copy Logs",
                          systemImage: model.copyFlash ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(SecondaryButtonStyle())
                .animation(.easeOut(duration: 0.15), value: model.copyFlash)
            }

            if model.hasUnsavedChanges {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.horiAmberInk)
                        .frame(width: 6, height: 6)
                    Text("Unsaved changes")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.trailing, 2)
                .transition(.opacity)
            } else if model.savedFlash {
                Text("Saved to driver")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.horiGreenInk)
                    .transition(.opacity)
            }

            Button {
                model.save()
            } label: {
                Label(model.savedFlash ? "Saved" : "Save",
                      systemImage: model.savedFlash ? "checkmark.circle.fill" : "square.and.arrow.down.fill")
                    .frame(minWidth: 62)
            }
            .buttonStyle(PrimaryButtonStyle())
            .help("Save remap and sensitivity settings to the driver (⌘S)")
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .background(
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                WindowDragArea()
            }
        )
        .animation(.easeOut(duration: 0.2), value: model.hasUnsavedChanges)
        .animation(.easeOut(duration: 0.2), value: model.savedFlash)
    }
}

// MARK: - Setup flow

struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    WindowDragArea().frame(width: 200, height: 28)
                }
                .frame(height: 34)
                Spacer()
                ZStack {
                    content
                        .id(setupKey)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
                .animation(.easeOut(duration: 0.22), value: setupKey)
                Spacer()
            }
            .padding(.horizontal, 28)
        }
    }

    private var setupKey: String {
        switch model.setupState {
        case .checking: return "checking"
        case .notInstalled: return "notInstalled"
        case .updateRequired(let version): return "updateRequired-\(version)"
        case .installing: return "installing"
        case .restartRequired(let installed, let loaded): return "restartRequired-\(installed)-\(loaded ?? "")"
        case .driverInstalledNoWheel(let installed): return "noWheel-\(installed)"
        case .wheelDetected(let info): return "wheelDetected-\(info.model)-\(info.version)-\(info.usbID)"
        case .ready: return "ready"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.setupState {
        case .checking:
            VStack(spacing: 14) {
                WheelMark()
                Text("Looking for the HORI wheel driver…")
                    .font(.system(size: 14, weight: .medium))
                ProgressView().controlSize(.small)
            }

        case .notInstalled:
            setupCard(
                badge: "Setup",
                title: "Driver not detected",
                message: "HORIDriver Tool talks to the HORIGIPWheel driver. It is not installed on this Mac yet. Install it now to use your HORI wheel.",
                icon: "arrow.down.circle.fill",
                primaryTitle: "Install Now?",
                primaryAction: { model.installDriver() },
                secondaryTitle: "Check Again",
                secondaryAction: { model.checkAgain() }
            )

        case .updateRequired(let installed):
            setupCard(
                badge: "Update needed",
                title: "Driver update needed",
                message: "Version \(installed) is installed. This app needs driver \(DriverInstall.minimumVersion). Install the new driver now.",
                icon: "arrow.triangle.2.circlepath.circle.fill",
                primaryTitle: "Install Now?",
                primaryAction: { model.installDriver() },
                secondaryTitle: "Check Again",
                secondaryAction: { model.checkAgain() }
            )

        case .installing:
            VStack(spacing: 14) {
                WheelMark()
                Text("Installing the driver…")
                    .font(.system(size: 15, weight: .semibold))
                Text("Enter your Mac password when macOS asks.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            }

        case .restartRequired(let installed, let loaded):
            VStack(spacing: 0) {
                setupCard(
                    badge: "Almost done",
                    title: "Restart your Mac",
                    message: restartMessage(installed: installed, loaded: loaded),
                    icon: "checkmark.seal.fill",
                    iconColor: .horiGreenInk,
                    primaryTitle: "Restart Mac",
                    primaryAction: { model.restartMac() },
                    secondaryTitle: "Check Again",
                    secondaryAction: { model.checkAgain() }
                )
            }

        case .driverInstalledNoWheel(let installed):
            VStack(spacing: 16) {
                WheelMark(size: 56)
                Text("Driver \(installed) is ready")
                    .font(.system(size: 15, weight: .semibold))
                Text("Connect your HORI wheel with the USB cable. HORIDriver Tool will continue when the wheel is found.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for the wheel…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Button("Check Again") { model.checkAgain() }
                    .buttonStyle(SecondaryButtonStyle())
            }

        case .wheelDetected(let info):
            wheelCard(info)

        case .ready:
            EmptyView()
        }
    }

    private func restartMessage(installed: String, loaded: String?) -> String {
        if let loaded = loaded {
            return "Driver \(installed) is installed. Version \(loaded) is still running until you restart. Restart your Mac, then open HORIDriver Tool again to finish setup."
        }
        return "Driver \(installed) is installed. Restart your Mac, then open HORIDriver Tool again to finish setup."
    }

    private func setupCard(badge: String, title: String, message: String, icon: String,
                           iconColor: Color = .horiAccentInk, primaryTitle: String,
                           primaryAction: @escaping () -> Void, secondaryTitle: String,
                           secondaryAction: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(iconColor)
            }
            Text(badge.uppercased())
                .font(.system(size: 10.5, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(iconColor)
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 430)
            HStack(spacing: 10) {
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(PrimaryButtonStyle())
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(34)
        .frame(maxWidth: 560)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func wheelCard(_ info: HORIInfo) -> some View {
        VStack(spacing: 16) {
            WheelMark(size: 62)
            Text("WHEEL DETECTED")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(Color.horiGreenInk)
            Text(info.model)
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
            Text("Ready to continue")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                infoRow("Connection", "USB")
                Divider().opacity(0.5)
                infoRow("USB ID", info.usbID)
                Divider().opacity(0.5)
                infoRow("Driver", "HORIGIPWheel \(info.version)")
                Divider().opacity(0.5)
                infoRow("Output mode", "Xbox 360 Wired Controller")
                Divider().opacity(0.5)
                infoRow("Force feedback", "Not supported yet")
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .frame(maxWidth: 400)

            Button {
                model.continueToApp()
            } label: {
                Label("Continue", systemImage: "arrow.right.circle.fill")
                    .frame(minWidth: 120)
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 2)
        }
        .padding(32)
        .frame(maxWidth: 540)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 9)
    }
}

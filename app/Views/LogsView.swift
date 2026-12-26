import SwiftUI

private struct LogBottomPreference: Equatable {
    var y: CGFloat
    var text: String
}

private struct LogBottomPreferenceKey: PreferenceKey {
    static var defaultValue = LogBottomPreference(y: 0, text: "")
    static func reduce(value: inout LogBottomPreference, nextValue: () -> LogBottomPreference) {
        value = nextValue()
    }
}

struct LogsView: View {
    @EnvironmentObject var model: AppModel

    @State private var followTail = true
    @State private var autoScrolling = false
    @State private var viewportHeight: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var lastLayoutWidth: CGFloat = 0
    @State private var lastSeenText: String?
    @FocusState private var logFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                CardTitle(text: "Driver + App log", icon: "doc.plaintext")
                Spacer()
                Text("\(lineCount) lines")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button {
                    model.refreshLogs()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button {
                    model.clearDriverLog()
                } label: {
                    Label("Clear driver log", systemImage: "trash")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(model.logText.isEmpty ? "Loading logs…" : model.logText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    Color.clear
                        .frame(height: 1)
                        .id("logBottom")
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: LogBottomPreferenceKey.self,
                                    value: LogBottomPreference(
                                        y: geo.frame(in: .named("logScroll")).maxY,
                                        text: model.logText
                                    )
                                )
                            }
                        )
                }
                .coordinateSpace(name: "logScroll")
                .focusable()
                .focused($logFocused)
                .accessibilityLabel("Driver and app log")
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                viewportHeight = geo.size.height
                                viewportWidth = geo.size.width
                                lastLayoutWidth = geo.size.width
                            }
                            .onChange(of: geo.size.height) { _, height in
                                viewportHeight = height
                            }
                            .onChange(of: geo.size.width) { _, width in
                                viewportWidth = width
                            }
                    }
                )
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .overlay(alignment: .bottomTrailing) {
                    if !followTail {
                        Button {
                            // Move focus to the log before this button is hidden.
                            logFocused = true
                            followTail = true
                            autoScrolling = true
                            proxy.scrollTo("logBottom", anchor: .bottom)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                autoScrolling = false
                            }
                        } label: {
                            Label("Jump to latest", systemImage: "arrow.down.to.line")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .padding(10)
                    }
                }
                .onPreferenceChange(LogBottomPreferenceKey.self) { value in
                    let textChanged = value.text != lastSeenText
                    if textChanged { lastSeenText = value.text }
                    guard viewportHeight > 0 else {
                        // The first callback can arrive before the geometry
                        // reports a height.  Keep lastSeenText updated so the
                        // first scroll is not mistaken for new log text.
                        return
                    }
                    if textChanged {
                        // New log text arrived.  Auto-scroll only when the user
                        // was following the tail (at/near the bottom); never
                        // yank a scrolled-up reader back down.
                        if followTail {
                            autoScrolling = true
                            DispatchQueue.main.async {
                                proxy.scrollTo("logBottom", anchor: .bottom)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    autoScrolling = false
                                }
                            }
                        } else if value.y <= viewportHeight + 4 {
                            // The log now fits on screen: follow the tail again
                            // and hide "Jump to latest" (same as the web UI).
                            followTail = true
                        }
                    } else if !autoScrolling {
                        // Same text: the sentinel moved because the user
                        // scrolled or the window resized.
                        let atBottom = value.y <= viewportHeight + 24
                        let widthChanged = viewportWidth > 0 && lastLayoutWidth > 0
                            && abs(viewportWidth - lastLayoutWidth) > 0.5
                        lastLayoutWidth = viewportWidth
                        if followTail && !atBottom && widthChanged {
                            // A width-only resize reflowed the log taller.
                            // Keep following instead of treating it as a
                            // user scroll (the web UI behaves the same way).
                            autoScrolling = true
                            DispatchQueue.main.async {
                                proxy.scrollTo("logBottom", anchor: .bottom)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    autoScrolling = false
                                }
                            }
                        } else if atBottom != followTail {
                            followTail = atBottom
                        }
                    }
                }
                .onChange(of: viewportHeight) { _, height in
                    // A resize can reflow the log taller or shorter.  Keep a
                    // follower pinned to the bottom, matching the web UI.
                    guard height > 0, followTail else { return }
                    autoScrolling = true
                    DispatchQueue.main.async {
                        proxy.scrollTo("logBottom", anchor: .bottom)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            autoScrolling = false
                        }
                    }
                }
                .onChange(of: viewportWidth) { _, width in
                    guard width > 0, followTail else { return }
                    autoScrolling = true
                    DispatchQueue.main.async {
                        proxy.scrollTo("logBottom", anchor: .bottom)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            autoScrolling = false
                        }
                    }
                }
                .onAppear {
                    lastSeenText = model.logText
                    followTail = true
                    model.refreshLogs()
                }
            }

            Text("The same log is saved at ~/Library/Logs/HORIDriverTool.log. The driver part shows why the wheel started, stopped or recovered. Use Copy Logs at the top right to share it.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var lineCount: Int {
        guard !model.logText.isEmpty else { return 0 }
        var text = model.logText
        if text.hasSuffix("\n") { text.removeLast() }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }
}

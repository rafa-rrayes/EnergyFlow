import SwiftUI
import AppKit

struct EnergyFlowPopoverView: View {
    @ObservedObject var monitor: PowerMonitor
    @Binding var displayMode: MenuBarDisplayMode
    @State private var showDetails = false
    @State private var isPopoverVisible = true
    @State private var isHoveringQuit = false
    @State private var isHoveringDetails = false

    private var metrics: PowerMetrics { monitor.metrics }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            Divider().opacity(0.5)

            // Centerpiece: Live Energy Flow Diagram
            EnergyFlowDiagramView(metrics: metrics, isVisible: isPopoverVisible)

            // Dynamic summary pills — only show active sources/drains
            HStack(spacing: 8) {
                if metrics.incomingWatts > 0.3 {
                    MetricPill(
                        label: "Incoming",
                        value: String(format: "%.1fW", metrics.incomingWatts),
                        color: .green
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                MetricPill(
                    label: "Usage",
                    value: String(format: "%.1fW", metrics.systemUsageWatts),
                    color: .orange
                )

                if metrics.outgoingWatts > 0.3 {
                    MetricPill(
                        label: "Outgoing",
                        value: String(format: "%.1fW", metrics.outgoingWatts),
                        color: .cyan
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .animation(.easeInOut(duration: 0.35), value: metrics.incomingWatts > 0.3)
            .animation(.easeInOut(duration: 0.35), value: metrics.outgoingWatts > 0.3)

            // Full-row clickable Battery Details & Options section
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    showDetails.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showDetails ? 90 : 0))
                            .animation(.easeInOut(duration: 0.18), value: showDetails)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("Battery Details & Options")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(isHoveringDetails ? .primary : .secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isHoveringDetails ? Color.primary.opacity(0.06) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringDetails = hovering
                }

                if showDetails {
                    VStack(spacing: 7) {
                        if metrics.hasBattery {
                            DetailRow(
                                label: "Battery Health",
                                value: "\(metrics.healthPercent)% (\(metrics.cycleCount) cycles)"
                            )
                            if metrics.temperatureC > 0 {
                                DetailRow(
                                    label: "Temperature",
                                    value: String(format: "%.1f °C", metrics.temperatureC)
                                )
                            }

                            HStack(spacing: 6) {
                                Text("Low Power Mode")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if monitor.isUpdatingLowPowerMode {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                                Toggle("", isOn: Binding(
                                    get: { metrics.isLowPowerMode },
                                    set: { newValue in
                                        monitor.setLowPowerMode(newValue)
                                    }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.mini)
                                .disabled(monitor.isUpdatingLowPowerMode)
                            }

                            Divider().opacity(0.4).padding(.vertical, 2)
                        }

                        HStack {
                            Text("Menu Bar")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: $displayMode) {
                                ForEach(MenuBarDisplayMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 118)
                        }

                        if monitor.canManageLoginItem {
                            HStack {
                                Text("Launch at Login")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { monitor.launchAtLogin },
                                    set: { newValue in
                                        monitor.setLaunchAtLogin(newValue)
                                    }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 8)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                PopoverWindowBridge(
                    targetHeight: geo.size.height,
                    onVisibilityChange: { visible in
                        isPopoverVisible = visible
                        if visible {
                            monitor.syncLaunchAtLoginState()
                            monitor.refresh()
                        }
                    }
                )
            }
        )
    }

    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "power")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Quit")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isHoveringQuit ? Color.primary.opacity(0.14) : Color.primary.opacity(0.08))
                        )
                        .foregroundStyle(isHoveringQuit ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("q", modifiers: .command)
                    .help("Quit EnergyFlow (⌘Q)")
                    .onHover { hovering in
                        isHoveringQuit = hovering
                    }

                    if metrics.isLowPowerMode {
                        Text("LOW POWER")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.yellow.opacity(0.22)))
                            .foregroundStyle(.yellow)
                    }
                }

                Text("Power Source: \(metrics.powerSourceLabel)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if let status = metrics.statusSubtitle {
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if metrics.hasBattery {
                Text("\(metrics.batteryLevel)%")
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MetricPill: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.quaternary.opacity(0.45))
        )
    }
}

/// Bridges the SwiftUI popover view to its backing MenuBarExtra NSWindow to:
/// 1. Keep the window height strictly locked to SwiftUI's content height (with top edge pinned),
///    preventing clipping on expand and leftover bands on retract.
/// 2. Track window visibility/occlusion so the 60 fps diagram pauses when the popover is closed.
private struct PopoverWindowBridge: NSViewRepresentable {
    let targetHeight: CGFloat
    let onVisibilityChange: (Bool) -> Void

    func makeNSView(context: Context) -> WindowBridgeView {
        let view = WindowBridgeView()
        view.targetHeight = targetHeight
        view.onVisibilityChange = onVisibilityChange
        return view
    }

    func updateNSView(_ nsView: WindowBridgeView, context: Context) {
        nsView.targetHeight = targetHeight
        nsView.onVisibilityChange = onVisibilityChange
        nsView.applyTargetHeight()
    }

    final class WindowBridgeView: NSView {
        var targetHeight: CGFloat = 0
        var onVisibilityChange: ((Bool) -> Void)?

        private var observers: [NSObjectProtocol] = []
        private var lastReportedVisible: Bool?

        deinit {
            removeObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()

            guard let window else {
                reportVisibility(false)
                return
            }

            let center = NotificationCenter.default
            observers.append(
                center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                    self?.syncVisibility()
                }
            )
            observers.append(
                center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                    self?.syncVisibility()
                    self?.applyTargetHeight()
                }
            )
            observers.append(
                center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    self?.reportVisibility(false)
                }
            )

            syncVisibility()
            applyTargetHeight()
        }

        func applyTargetHeight() {
            guard targetHeight > 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                let currentContentWidth = window.contentRect(forFrameRect: window.frame).width
                let targetContentSize = NSSize(width: currentContentWidth, height: self.targetHeight)
                let newFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
                guard abs(window.frame.height - newFrameSize.height) > 0.5 else { return }

                var frame = window.frame
                let topY = frame.maxY
                frame.size.height = newFrameSize.height
                frame.origin.y = topY - newFrameSize.height
                window.setFrame(frame, display: true, animate: false)
            }
        }

        private func syncVisibility() {
            guard let window else {
                reportVisibility(false)
                return
            }
            let visible = window.isVisible && window.occlusionState.contains(.visible)
            reportVisibility(visible)
        }

        private func reportVisibility(_ visible: Bool) {
            guard lastReportedVisible != visible else { return }
            lastReportedVisible = visible
            DispatchQueue.main.async { [weak self] in
                self?.onVisibilityChange?(visible)
            }
        }

        private func removeObservers() {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers.removeAll()
        }
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
    }
}

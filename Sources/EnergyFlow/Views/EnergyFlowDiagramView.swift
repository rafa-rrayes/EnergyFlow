import SwiftUI

/// Holds continuous per-path animation phase and smoothly damped layout presence
/// so both dot speeds and node/curve positions morph at 60 fps without any jumps.
private final class FlowAnimationState {
    var lastTime: TimeInterval?

    // Continuous phases [0, 1)
    var incomingPhase: Double = 0
    var batteryPhase: Double = 0
    var usagePhase: Double = 0
    var outgoingPhase: Double = 0

    // Smoothly damped presence [0, 1] for dynamic show/hide and layout morphing
    var incomingPresence: Double = 0
    var outgoingPresence: Double = 0
    var batteryActivePresence: Double = 1
    private var initialized = false

    func resetTimestamp() {
        lastTime = nil
    }

    func advance(to now: TimeInterval, metrics: PowerMetrics) {
        let targetIn: Double = metrics.incomingWatts > 0.3 ? 1.0 : 0.0
        let targetOut: Double = metrics.outgoingWatts > 0.3 ? 1.0 : 0.0
        let targetBatActive: Double = abs(metrics.batteryFlowWatts) > 0.3 ? 1.0 : 0.0

        if !initialized {
            incomingPresence = targetIn
            outgoingPresence = targetOut
            batteryActivePresence = targetBatActive
            lastTime = now
            initialized = true
            return
        }

        defer { lastTime = now }
        guard let last = lastTime else { return }
        let dt = min(0.05, max(0, now - last))

        // Exponential smoothing for silky layout transitions (~0.35s settle)
        let alpha = 1.0 - exp(-dt * 8.5)
        incomingPresence += (targetIn - incomingPresence) * alpha
        outgoingPresence += (targetOut - outgoingPresence) * alpha
        batteryActivePresence += (targetBatActive - batteryActivePresence) * alpha

        if abs(incomingPresence - targetIn) < 0.002 { incomingPresence = targetIn }
        if abs(outgoingPresence - targetOut) < 0.002 { outgoingPresence = targetOut }
        if abs(batteryActivePresence - targetBatActive) < 0.002 { batteryActivePresence = targetBatActive }

        incomingPhase = (incomingPhase + dt * speed(for: metrics.incomingWatts)).truncatingRemainder(dividingBy: 1.0)
        batteryPhase = (batteryPhase + dt * speed(for: abs(metrics.batteryFlowWatts))).truncatingRemainder(dividingBy: 1.0)
        usagePhase = (usagePhase + dt * speed(for: metrics.systemUsageWatts)).truncatingRemainder(dividingBy: 1.0)
        outgoingPhase = (outgoingPhase + dt * speed(for: metrics.outgoingWatts)).truncatingRemainder(dividingBy: 1.0)
    }

    private func speed(for watts: Double) -> Double {
        guard watts > 0.3 else { return 0 }
        return min(1.45, max(0.35, 0.32 + watts * 0.016))
    }
}

/// Computed normalized coordinates (0...1) for all nodes and connection anchors,
/// smoothly interpolated from (incomingPresence, outgoingPresence).
/// Every node's visual icon/capsule center is anchored directly at its center point
/// so flow lines align dead-center across Incoming, Hub, Battery, Usage, and Outgoing.
private struct DiagramLayout {
    let incomingCenter: CGPoint
    let incomingAnchor: CGPoint
    let hub: CGPoint
    let batteryCenter: CGPoint
    let batteryAnchor: CGPoint
    let usageCenter: CGPoint
    let usageAnchor: CGPoint
    let outgoingCenter: CGPoint
    let outgoingAnchor: CGPoint
    let batteryIsLeftSource: CGFloat // 1 when battery is on left, 0 when bottom-center

    init(inP: Double, outP: Double, hasBattery: Bool) {
        let pIn = CGFloat(inP)
        let pOut = CGFloat(outP)
        self.batteryIsLeftSource = hasBattery ? (1.0 - pIn) : 0.0

        // Hub sits slightly higher when charging with battery below, and centered vertically otherwise
        let hubY: CGFloat = hasBattery ? Self.lerp(0.44, 0.34, pIn) : 0.44
        let hubX: CGFloat = hasBattery ? Self.lerp(Self.lerp(0.54, 0.50, pOut), 0.50, pIn) : 0.50
        hub = CGPoint(x: hubX, y: hubY)

        // Incoming stays on left, icon circle centered directly on hubY
        incomingCenter = CGPoint(x: 0.16, y: hubY)
        incomingAnchor = CGPoint(x: 0.23, y: hubY)

        // Battery capsule:
        // - On battery (pIn=0): left side, capsule dead-level with hubY
        // - Charging (pIn=1): bottom center beneath hub
        let batLeftX = Self.lerp(0.22, 0.20, pOut)
        let batX = Self.lerp(batLeftX, 0.50, pIn)
        let batY = Self.lerp(hubY, 0.74, pIn)
        batteryCenter = CGPoint(x: batX, y: batY)

        // Battery anchor smoothly moves from right edge of capsule (when on left) to top edge (when bottom-center)
        let batAnchorX = Self.lerp(batLeftX + 0.145, 0.50, pIn)
        let batAnchorY = Self.lerp(hubY, 0.64, pIn)
        batteryAnchor = CGPoint(x: batAnchorX, y: batAnchorY)

        // Usage:
        // - Without outgoing (pOut=0): icon circle dead-level with hubY
        // - With outgoing (pOut=1): top-right
        let usageX = Self.lerp(Self.lerp(0.80, 0.84, pIn), 0.84, pOut)
        let usageY = Self.lerp(hubY, 0.21, pOut)
        usageCenter = CGPoint(x: usageX, y: usageY)
        usageAnchor = CGPoint(x: usageX - 0.07, y: usageY)

        // Outgoing: bottom-right (fades in/out with pOut)
        outgoingCenter = CGPoint(x: 0.84, y: 0.60)
        outgoingAnchor = CGPoint(x: 0.77, y: 0.60)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }
}

/// Live animated, dynamically morphing energy flow diagram.
/// Unused sources/drains smoothly fade out and remaining nodes re-center.
struct EnergyFlowDiagramView: View {
    let metrics: PowerMetrics
    let isVisible: Bool
    @State private var anim = FlowAnimationState()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isVisible)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let _ = anim.advance(to: now, metrics: metrics)
            let layout = DiagramLayout(
                inP: anim.incomingPresence,
                outP: anim.outgoingPresence,
                hasBattery: metrics.hasBattery
            )

            ZStack {
                // Background card
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
                    )

                // Animated flow paths canvas
                Canvas { context, size in
                    drawFlowPaths(in: &context, size: size, layout: layout)
                }

                // Node overlays locked to the exact same interpolated icon-center coordinates
                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height

                    // Left: Incoming (only shown when active / fading)
                    if anim.incomingPresence > 0.01 {
                        FlowNodeView(
                            title: "Incoming",
                            watts: metrics.incomingWatts,
                            subtitle: metrics.adapterMaxWatts > 0
                                ? "\(Int(metrics.adapterMaxWatts.rounded()))W Max"
                                : "Adapter",
                            icon: "bolt.fill",
                            tint: .green
                        )
                        .opacity(anim.incomingPresence)
                        .scaleEffect(0.85 + 0.15 * anim.incomingPresence)
                        .position(x: w * layout.incomingCenter.x, y: h * layout.incomingCenter.y)
                    }

                    // Battery (glides smoothly between left source and bottom-center hub)
                    if metrics.hasBattery {
                        BatteryHubNodeView(metrics: metrics)
                            .position(x: w * layout.batteryCenter.x, y: h * layout.batteryCenter.y)
                    }

                    // Top/Center Right: System Usage (always present)
                    FlowNodeView(
                        title: nil,
                        watts: metrics.systemUsageWatts,
                        subtitle: nil,
                        icon: "laptopcomputer",
                        tint: .orange
                    )
                    .position(x: w * layout.usageCenter.x, y: h * layout.usageCenter.y)

                    // Bottom Right: Outgoing (only shown when active / fading)
                    if anim.outgoingPresence > 0.01 {
                        FlowNodeView(
                            title: "Outgoing",
                            watts: metrics.outgoingWatts,
                            subtitle: "External",
                            icon: "arrow.up.right.circle.fill",
                            tint: .cyan
                        )
                        .opacity(anim.outgoingPresence)
                        .scaleEffect(0.85 + 0.15 * anim.outgoingPresence)
                        .position(x: w * layout.outgoingCenter.x, y: h * layout.outgoingCenter.y)
                    }
                }
            }
            .frame(height: 196)
        }
        .onChange(of: isVisible) { _, visible in
            if visible {
                anim.resetTimestamp()
            }
        }
    }

    // MARK: - Bezier Flow Drawing

    private func drawFlowPaths(in context: inout GraphicsContext, size: CGSize, layout: DiagramLayout) {
        let w = size.width
        let h = size.height

        func pt(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * w, y: p.y * h)
        }

        let incomingPt = pt(layout.incomingAnchor)
        let hubPt = pt(layout.hub)
        let batteryPt = pt(layout.batteryAnchor)
        let usagePt = pt(layout.usageAnchor)
        let outgoingPt = pt(layout.outgoingAnchor)

        // 1. Incoming -> Hub
        if anim.incomingPresence > 0.01 {
            drawCurvedFlow(
                in: &context,
                from: incomingPt,
                to: hubPt,
                control1: CGPoint(x: incomingPt.x + (hubPt.x - incomingPt.x) * 0.4, y: incomingPt.y),
                control2: CGPoint(x: incomingPt.x + (hubPt.x - incomingPt.x) * 0.7, y: hubPt.y),
                watts: metrics.incomingWatts,
                color: .green,
                phase: anim.incomingPhase,
                presence: anim.incomingPresence
            )
        }

        // 2. Hub <-> Battery
        if metrics.hasBattery {
            let batteryWatts = abs(metrics.batteryFlowWatts)
            let isDischargingBattery = metrics.batteryFlowWatts < -0.3
            let isChargingBattery = metrics.batteryFlowWatts > 0.3

            let batMidX = (batteryPt.x + hubPt.x) * 0.5
            let batMidY = (batteryPt.y + hubPt.y) * 0.5
            let batC1 = CGPoint(
                x: lerp(batteryPt.x, batMidX, layout.batteryIsLeftSource),
                y: lerp(batMidY, batteryPt.y, layout.batteryIsLeftSource)
            )
            let batC2 = CGPoint(
                x: lerp(hubPt.x, batMidX, layout.batteryIsLeftSource),
                y: lerp(batMidY, hubPt.y, layout.batteryIsLeftSource)
            )

            if isDischargingBattery {
                let dischargeColor: Color = metrics.batteryLevel <= 20
                    ? .red
                    : (metrics.isLowPowerMode ? .yellow : .orange)
                drawCurvedFlow(
                    in: &context,
                    from: batteryPt,
                    to: hubPt,
                    control1: batC1,
                    control2: batC2,
                    watts: batteryWatts,
                    color: dischargeColor,
                    phase: anim.batteryPhase,
                    presence: max(0.25, anim.batteryActivePresence)
                )
            } else if isChargingBattery {
                drawCurvedFlow(
                    in: &context,
                    from: hubPt,
                    to: batteryPt,
                    control1: batC2,
                    control2: batC1,
                    watts: batteryWatts,
                    color: .green,
                    phase: anim.batteryPhase,
                    presence: max(0.25, anim.batteryActivePresence)
                )
            } else {
                // Battery idle (e.g. 100% charged on AC): subtle quiet connector
                drawCurvedFlow(
                    in: &context,
                    from: hubPt,
                    to: batteryPt,
                    control1: batC2,
                    control2: batC1,
                    watts: 0,
                    color: .green,
                    phase: anim.batteryPhase,
                    presence: 0.35
                )
            }
        }

        // 3. Hub -> Usage
        let usageDx = usagePt.x - hubPt.x
        drawCurvedFlow(
            in: &context,
            from: hubPt,
            to: usagePt,
            control1: CGPoint(x: hubPt.x + usageDx * 0.45, y: hubPt.y),
            control2: CGPoint(x: hubPt.x + usageDx * 0.55, y: usagePt.y),
            watts: metrics.systemUsageWatts,
            color: .orange,
            phase: anim.usagePhase,
            presence: 1.0
        )

        // 4. Hub -> Outgoing
        if anim.outgoingPresence > 0.01 {
            let outDx = outgoingPt.x - hubPt.x
            drawCurvedFlow(
                in: &context,
                from: hubPt,
                to: outgoingPt,
                control1: CGPoint(x: hubPt.x + outDx * 0.45, y: hubPt.y),
                control2: CGPoint(x: hubPt.x + outDx * 0.55, y: outgoingPt.y),
                watts: metrics.outgoingWatts,
                color: .cyan,
                phase: anim.outgoingPhase,
                presence: anim.outgoingPresence
            )
        }

        // Central power bus dot
        let hubRadius: CGFloat = 5.5
        let hubRect = CGRect(x: hubPt.x - hubRadius, y: hubPt.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
        let hubColor: Color
        if metrics.incomingWatts > 0.3 {
            hubColor = .green
        } else if metrics.hasBattery && metrics.batteryLevel <= 20 {
            hubColor = .red
        } else if metrics.isLowPowerMode {
            hubColor = .yellow
        } else {
            hubColor = .orange
        }
        context.fill(Path(ellipseIn: hubRect), with: .color(hubColor.opacity(0.25)))
        let innerRect = hubRect.insetBy(dx: 2.2, dy: 2.2)
        context.fill(Path(ellipseIn: innerRect), with: .color(hubColor))
    }

    private func drawCurvedFlow(
        in context: inout GraphicsContext,
        from p0: CGPoint,
        to p3: CGPoint,
        control1 p1: CGPoint,
        control2 p2: CGPoint,
        watts: Double,
        color: Color,
        phase: Double,
        presence: Double
    ) {
        var path = Path()
        path.move(to: p0)
        path.addCurve(to: p3, control1: p1, control2: p2)

        let isActive = watts > 0.3
        let trackWidth: CGFloat = isActive ? min(4.0, max(1.8, 1.5 + CGFloat(watts) * 0.04)) : 1.5
        context.stroke(
            path,
            with: .color(isActive ? color.opacity(0.32 * presence) : Color.primary.opacity(0.14 * presence)),
            style: StrokeStyle(lineWidth: trackWidth, lineCap: .round)
        )

        guard isActive, presence > 0.05 else { return }

        let particleCount = 2
        for i in 0..<particleCount {
            let offset = Double(i) / Double(particleCount)
            let t = CGFloat((phase + offset).truncatingRemainder(dividingBy: 1.0))
            let pt = cubicBezierPoint(t: t, p0: p0, p1: p1, p2: p2, p3: p3)

            let edgeAlpha = min(1.0, min(t * 5.0, (1.0 - t) * 5.0)) * CGFloat(presence)
            let glowR: CGFloat = 5.0
            let coreR: CGFloat = 2.6

            context.fill(
                Path(ellipseIn: CGRect(x: pt.x - glowR, y: pt.y - glowR, width: glowR * 2, height: glowR * 2)),
                with: .color(color.opacity(0.30 * Double(edgeAlpha)))
            )
            context.fill(
                Path(ellipseIn: CGRect(x: pt.x - coreR, y: pt.y - coreR, width: coreR * 2, height: coreR * 2)),
                with: .color(color.opacity(0.95 * Double(edgeAlpha)))
            )
        }
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private func cubicBezierPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGPoint {
        let mt = 1 - t
        let mt2 = mt * mt
        let t2 = t * t
        let a = mt2 * mt
        let b = 3 * mt2 * t
        let c = 3 * mt * t2
        let d = t2 * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }
}

// MARK: - Diagram Nodes

/// Icon-centered node so the 30pt badge aligns strictly on the flow axis
/// while wattage and optional labels hang cleanly underneath.
private struct FlowNodeView: View {
    let title: String?
    let watts: Double
    let subtitle: String?
    let icon: String
    let tint: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.18))
                .frame(width: 30, height: 30)
                .overlay(
                    Circle()
                        .strokeBorder(tint.opacity(0.55), lineWidth: 1)
                )

            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 30, height: 30)
        .overlay(alignment: .top) {
            VStack(spacing: 2) {
                Text(String(format: "%.1f W", watts))
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)

                if let title {
                    Text(title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(width: 86)
            .fixedSize()
            .offset(y: 34)
        }
    }
}

/// Capsule-centered battery node so the capsule aligns strictly on the flow axis
/// while the net wattage label hangs cleanly underneath.
private struct BatteryHubNodeView: View {
    let metrics: PowerMetrics

    private var accent: Color {
        if metrics.batteryDirection == .charging { return .green }
        if metrics.externalConnected && metrics.batteryDirection != .discharging { return .green }
        if metrics.batteryLevel <= 20 { return .red }
        if metrics.isLowPowerMode { return .yellow }
        return .orange
    }

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(accent.opacity(0.8), lineWidth: 1.2)
                        .frame(width: 24, height: 12)

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(accent)
                        .frame(width: max(2, 20 * CGFloat(max(0, min(100, metrics.batteryLevel))) / 100.0), height: 8)
                        .padding(.leading, 2)
                }

                RoundedRectangle(cornerRadius: 0.8, style: .continuous)
                    .fill(accent.opacity(0.7))
                    .frame(width: 1.6, height: 4.5)
            }

            Text("\(metrics.batteryLevel)%")
                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(accent.opacity(0.14))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                )
        )
        .overlay(alignment: .top) {
            Text(netBatteryText)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
                .fixedSize()
                .offset(y: 28)
        }
    }

    private var netBatteryText: String {
        if metrics.batteryFlowWatts > 0.3 {
            return String(format: "+%.1f W charging", metrics.batteryFlowWatts)
        } else if metrics.batteryFlowWatts < -0.3 {
            return String(format: "%.1f W draining", metrics.batteryFlowWatts)
        } else if metrics.fullyCharged {
            return "Fully Charged"
        } else {
            return "Idle (0.0 W)"
        }
    }
}

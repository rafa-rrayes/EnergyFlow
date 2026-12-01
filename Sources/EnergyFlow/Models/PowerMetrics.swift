import Foundation

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case iconOnly = "Icon Only"
    case iconAndWatts = "Icon + Watts"

    var id: String { rawValue }
}

enum FlowDirection: Equatable {
    case charging
    case discharging
    case idle
}

struct PowerMetrics: Equatable {
    var batteryLevel: Int = 0
    var isCharging: Bool = false
    var externalConnected: Bool = false
    var fullyCharged: Bool = false
    var isLowPowerMode: Bool = false

    /// Watts entering the Mac from AC / USB-C PD charger (always >= 0)
    var incomingWatts: Double = 0.0
    /// Watts consumed by the Mac itself (CPU, GPU, display, fans, etc., always >= 0)
    var systemUsageWatts: Double = 0.0
    /// Watts supplied to external devices via USB-C / Thunderbolt (always >= 0)
    var outgoingWatts: Double = 0.0
    /// Net watts into battery (> 0 charging, < 0 discharging)
    var batteryFlowWatts: Double = 0.0

    var adapterMaxWatts: Double = 0.0
    var adapterName: String? = nil

    var voltageV: Double = 0.0
    var amperageA: Double = 0.0
    var temperatureC: Double = 0.0
    var cycleCount: Int = 0
    var healthPercent: Int = 100
    var timeRemainingMinutes: Int? = nil

    var hasBattery: Bool = true

    var powerSourceLabel: String {
        if externalConnected {
            if adapterMaxWatts > 0 {
                return "Power Adapter (\(Int(adapterMaxWatts.rounded()))W)"
            }
            return "Power Adapter"
        }
        return "Battery"
    }

    var batteryDirection: FlowDirection {
        if batteryFlowWatts > 0.3 { return .charging }
        if batteryFlowWatts < -0.3 { return .discharging }
        return .idle
    }

    var formattedTimeRemaining: String? {
        guard let mins = timeRemainingMinutes, mins > 0, mins < 60 * 48 else { return nil }
        let activelyCharging = isCharging || batteryFlowWatts > 0.5
        let activelyDraining = !externalConnected || batteryFlowWatts < -0.5

        guard activelyCharging || activelyDraining else { return nil }

        let hours = mins / 60
        let rem = mins % 60
        let verb = activelyCharging ? "until full" : "remaining"
        if hours > 0 {
            return "\(hours)h \(rem)m \(verb)"
        }
        return "\(rem)m \(verb)"
    }

    var statusSubtitle: String? {
        if let time = formattedTimeRemaining {
            return time
        }
        guard hasBattery else { return nil }
        if externalConnected {
            if fullyCharged {
                return "Fully Charged"
            }
            if !isCharging && abs(batteryFlowWatts) <= 0.4 {
                return batteryLevel >= 75 ? "Charging On Hold" : "Not Charging"
            }
        }
        return nil
    }

    var netMenuBarWatts: Double {
        if incomingWatts > 0.3 {
            return incomingWatts
        }
        return max(systemUsageWatts + outgoingWatts, abs(batteryFlowWatts))
    }
}

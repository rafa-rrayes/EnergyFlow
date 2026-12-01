import Foundation
import AppKit
import IOKit
import IOKit.ps
import Combine
import ServiceManagement

@MainActor
final class PowerMonitor: ObservableObject {
    @Published var metrics = PowerMetrics()
    @Published var isUpdatingLowPowerMode = false
    @Published var launchAtLogin = false

    let canManageLoginItem: Bool

    private let smc = SMCReader()
    private let usbPortKeys = ["PU0R", "PU1R", "PU2R", "PU3R", "PU4R", "PU5R"]
    private lazy var hasSMCUSBSensors: Bool = {
        usbPortKeys.contains { smc.hasKey($0) }
    }()

    private var timer: Timer?
    private var powerStateObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var runLoopSource: CFRunLoopSource?

    /// Smoothed battery wattage used solely for fallback time-remaining estimates
    /// while macOS temporarily reports 65535 ("calculating") after plug/unplug.
    private var smoothedBatteryWattsForEstimate: Double?
    private var lastEstimateChargingState: Bool?

    init() {
        canManageLoginItem = Bundle.main.bundleURL.pathExtension == "app"
        syncLaunchAtLoginState()
        refresh()
        startMonitoring()
    }

    deinit {
        timer?.invalidate()
        if let observer = powerStateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func startMonitoring() {
        let newTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        newTimer.tolerance = 0.15
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer

        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.smoothedBatteryWattsForEstimate = nil
                self?.refresh()
            }
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                monitor.refresh()
            }
        }, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    func syncLaunchAtLoginState() {
        guard canManageLoginItem else {
            launchAtLogin = false
            return
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard canManageLoginItem else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Re-sync UI to actual system state if user cancels or registration fails
        }
        syncLaunchAtLoginState()
    }

    func setLowPowerMode(_ enabled: Bool) {
        guard !isUpdatingLowPowerMode else { return }
        isUpdatingLowPowerMode = true
        let value = enabled ? 1 : 0

        Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [
                "-e",
                "do shell script \"/usr/bin/pmset -a lowpowermode \(value)\" with administrator privileges"
            ]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try? process.run()
            process.waitUntilExit()

            await MainActor.run { [weak self] in
                self?.isUpdatingLowPowerMode = false
                self?.refresh()
            }
        }
    }

    func refresh() {
        var next = PowerMetrics()
        next.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        let batteryProps = readAppleSmartBatteryProperties()
        if let props = batteryProps, !props.isEmpty {
            next.hasBattery = true

            let batteryData = props["BatteryData"] as? [String: Any]

            let currentCap = intValue(props["CurrentCapacity"]) ?? 0
            let maxCap = max(1, intValue(props["MaxCapacity"]) ?? 100)
            if maxCap <= 100 {
                next.batteryLevel = min(100, max(0, currentCap))
            } else {
                next.batteryLevel = min(100, max(0, Int((Double(currentCap) / Double(maxCap) * 100.0).rounded())))
            }

            let rawCurrent = intValue(props["AppleRawCurrentCapacity"])
                ?? intValue(batteryData?["AppleRawCurrentCapacity"])
                ?? intValue(batteryData?["RemainingCapacity"])
            let rawMax = intValue(props["AppleRawMaxCapacity"])
                ?? intValue(batteryData?["AppleRawMaxCapacity"])
                ?? intValue(batteryData?["FullChargeCapacity"])
                ?? maxCap
            let designCap = intValue(props["DesignCapacity"])
                ?? intValue(batteryData?["DesignCapacity"])
                ?? rawMax
            if designCap > 0 {
                next.healthPercent = min(100, max(1, Int((Double(rawMax) / Double(designCap) * 100.0).rounded())))
            }

            next.isCharging = (props["IsCharging"] as? Bool) ?? false
            next.externalConnected = (props["ExternalConnected"] as? Bool) ?? false
            next.fullyCharged = (props["FullyCharged"] as? Bool) ?? false
            next.cycleCount = intValue(props["CycleCount"]) ?? 0

            let voltageMV = doubleValue(props["Voltage"]) ?? 0
            let instantAmperageMA = signedInt64Value(props["InstantAmperage"])
                ?? signedInt64Value(props["Amperage"])
                ?? 0

            next.voltageV = voltageMV / 1000.0
            next.amperageA = Double(instantAmperageMA) / 1000.0

            if let tempRaw = doubleValue(props["Temperature"]), tempRaw > 0 {
                let tempC = (tempRaw / 100.0) - 273.15
                if tempC > 0 && tempC < 100 {
                    next.temperatureC = tempC
                }
            }

            if let timeRem = intValue(props["TimeRemaining"]), timeRem > 0, timeRem < 65535 {
                next.timeRemainingMinutes = timeRem
            } else if next.isCharging,
                      let toFull = intValue(props["AvgTimeToFull"]) ?? intValue(batteryData?["AvgTimeToFull"]),
                      toFull > 0, toFull < 65535 {
                next.timeRemainingMinutes = toFull
            } else if !next.externalConnected,
                      let toEmpty = intValue(props["AvgTimeToEmpty"]) ?? intValue(batteryData?["AvgTimeToEmpty"]),
                      toEmpty > 0, toEmpty < 65535 {
                next.timeRemainingMinutes = toEmpty
            }

            // Adapter details
            var adapterMeasuredWatts: Double = 0
            if let adapter = props["AdapterDetails"] as? [String: Any] {
                next.adapterMaxWatts = doubleValue(adapter["Watts"]) ?? 0
                next.adapterName = (adapter["Name"] as? String) ?? (adapter["Description"] as? String)
                if let aV = doubleValue(adapter["Voltage"]), let aC = doubleValue(adapter["Current"]) {
                    adapterMeasuredWatts = (aV * aC) / 1_000_000.0
                }
            }

            // Primary source: live AppleSMC sensors (PSTR = system power, PDTR = adapter input),
            // which update every ~1 second (responding immediately to brightness/CPU changes).
            // Fall back to AppleSmartBattery's PowerTelemetryData or Voltage * InstantAmperage if SMC is unavailable.
            var incoming: Double = 0
            var totalSystemLoad: Double = 0
            var batteryWatts: Double = 0

            let smcSystemTotal = sanitizePower(smc.readDouble(key: "PSTR"))
            let smcPowerIn = sanitizePower(smc.readDouble(key: "PDTR"))

            if let smcSys = smcSystemTotal, smcSys > 0.05 {
                totalSystemLoad = smcSys
                if next.externalConnected {
                    if let smcIn = smcPowerIn, smcIn > 0.1 {
                        incoming = smcIn
                    } else if adapterMeasuredWatts > 0.1 {
                        incoming = adapterMeasuredWatts
                    } else {
                        let fallbackBat = (voltageMV * Double(instantAmperageMA)) / 1_000_000.0
                        incoming = max(0, totalSystemLoad + fallbackBat)
                    }
                    batteryWatts = incoming - totalSystemLoad

                    // Prevent tiny SMC calibration drift (~0.3–0.6W) from showing phantom
                    // battery charging/draining when the battery is genuinely idle on AC.
                    if abs(instantAmperageMA) < 25 && !next.isCharging && abs(batteryWatts) < 1.2 {
                        batteryWatts = 0
                        incoming = totalSystemLoad
                    }
                } else {
                    incoming = 0
                    batteryWatts = -totalSystemLoad
                }
            } else if let telemetry = props["PowerTelemetryData"] as? [String: Any],
                      let telLoadMW = doubleValue(telemetry["SystemLoad"]),
                      let telBatteryMW = signedInt64Value(telemetry["BatteryPower"]) {

                totalSystemLoad = max(0, telLoadMW / 1000.0)
                batteryWatts = Double(telBatteryMW) / 1000.0

                if next.externalConnected {
                    if let telInMW = doubleValue(telemetry["SystemPowerIn"]), telInMW > 0 {
                        incoming = telInMW / 1000.0
                    } else if let vIn = doubleValue(telemetry["SystemVoltageIn"]),
                              let cIn = doubleValue(telemetry["SystemCurrentIn"]),
                              vIn > 0, cIn > 0 {
                        incoming = (vIn * cIn) / 1_000_000.0
                    } else {
                        incoming = max(0, totalSystemLoad + batteryWatts)
                    }
                } else {
                    incoming = 0
                }
            } else {
                batteryWatts = (voltageMV * Double(instantAmperageMA)) / 1_000_000.0
                if next.externalConnected {
                    incoming = adapterMeasuredWatts > 0.1 ? adapterMeasuredWatts : max(0, batteryWatts)
                    totalSystemLoad = max(0, incoming - batteryWatts)
                } else {
                    incoming = 0
                    totalSystemLoad = max(0, -batteryWatts)
                }
            }

            // Measure real outgoing power supplied to external USB-C / USB devices.
            // On Macs with SMC USB-C sensors (Apple Silicon), trust SMC directly to avoid
            // false descriptor-based wattage for low-power USB dongles.
            let rawOutgoing: Double
            if hasSMCUSBSensors {
                rawOutgoing = readSMCOutgoingUSBPowerWatts()
            } else {
                rawOutgoing = readExternalUSBPowerWatts()
            }
            let usbOutgoing = min(totalSystemLoad, rawOutgoing)

            next.incomingWatts = max(0, incoming)
            next.batteryFlowWatts = batteryWatts
            next.outgoingWatts = usbOutgoing
            next.systemUsageWatts = max(0, totalSystemLoad - usbOutgoing)

            // Update smoothed battery wattage for stable fallback time estimates
            let isChargingFlow = batteryWatts > 0.5
            if lastEstimateChargingState != isChargingFlow {
                smoothedBatteryWattsForEstimate = batteryWatts
                lastEstimateChargingState = isChargingFlow
            } else if let prev = smoothedBatteryWattsForEstimate {
                smoothedBatteryWattsForEstimate = prev * 0.72 + batteryWatts * 0.28
            } else {
                smoothedBatteryWattsForEstimate = batteryWatts
            }

            // Fallback live time estimate when macOS temporarily reports 65535/0 (calculating)
            if next.timeRemainingMinutes == nil,
               let rawCur = rawCurrent,
               rawMax > 100,
               next.voltageV > 5 {
                let estWatts = smoothedBatteryWattsForEstimate ?? batteryWatts
                if estWatts > 0.5, rawMax > rawCur {
                    let whToFull = (Double(rawMax - rawCur) * next.voltageV) / 1000.0
                    let mins = Int(((whToFull / estWatts) * 60.0).rounded())
                    if mins > 0 && mins < 60 * 48 {
                        next.timeRemainingMinutes = mins
                    }
                } else if estWatts < -0.5, rawCur > 0 {
                    let whRemaining = (Double(rawCur) * next.voltageV) / 1000.0
                    let mins = Int(((whRemaining / abs(estWatts)) * 60.0).rounded())
                    if mins > 0 && mins < 60 * 48 {
                        next.timeRemainingMinutes = mins
                    }
                }
            }
        } else {
            populateFromIOPowerSources(&next)
        }

        if metrics != next {
            metrics = next
        }
    }

    /// Reads live hardware-measured outgoing power on Apple Silicon USB-C ports via SMC (`PU0R`–`PU5R`).
    private func readSMCOutgoingUSBPowerWatts() -> Double {
        var total: Double = 0
        for key in usbPortKeys {
            if let val = sanitizePower(smc.readDouble(key: key)), val > 0.15 {
                total += val
            }
        }
        return total > 0.2 ? total : 0.0
    }

    /// Fallback for Macs without SMC USB-C port sensors: reads allocated bus power for external USB devices.
    private func readExternalUSBPowerWatts() -> Double {
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)
        guard kr == kIOReturnSuccess else { return 0 }
        defer { IOObjectRelease(iterator) }

        var totalMilliwatts: Double = 0
        var device = IOIteratorNext(iterator)
        while device != 0 {
            defer {
                IOObjectRelease(device)
                device = IOIteratorNext(iterator)
            }

            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(device, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let dict = props?.takeRetainedValue() as? [String: Any]
            else {
                continue
            }

            // Skip internal/built-in devices (keyboard, trackpad, webcam, internal hubs)
            if (dict["Built-In"] as? Bool) == true { continue }
            if let nonRemovable = dict["non-removable"] as? String, nonRemovable.lowercased() == "yes" { continue }

            // USB bus power is 5V * allocated mA
            if let allocatedMA = doubleValue(dict["UsbPowerSinkAllocation"])
                ?? doubleValue(dict["kUSBConfigurationCurrentOverride"])
                ?? doubleValue(dict["kUSBPowerAllocated"])
                ?? doubleValue(dict["kUSBCurrentAllocated"]),
               allocatedMA > 0 {
                totalMilliwatts += allocatedMA * 5.0
            }
        }

        let watts = totalMilliwatts / 1000.0
        return watts > 0.2 ? watts : 0.0
    }

    private func populateFromIOPowerSources(_ next: inout PowerMetrics) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let desc = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue() as? [String: Any]
        else {
            next.hasBattery = false
            let smcSys = sanitizePower(smc.readDouble(key: "PSTR")) ?? 0
            let smcOut = hasSMCUSBSensors ? readSMCOutgoingUSBPowerWatts() : 0
            let usbOut = min(smcSys, smcOut)
            next.incomingWatts = smcSys
            next.outgoingWatts = usbOut
            next.systemUsageWatts = max(0, smcSys - usbOut)
            next.externalConnected = true
            return
        }

        next.hasBattery = true
        next.batteryLevel = (desc[kIOPSCurrentCapacityKey] as? Int) ?? 0
        next.isCharging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
        let sourceState = (desc[kIOPSPowerSourceStateKey] as? String) ?? ""
        next.externalConnected = (sourceState == kIOPSACPowerValue)
        if let t = desc[kIOPSTimeToEmptyKey] as? Int, t > 0 {
            next.timeRemainingMinutes = t
        } else if let t = desc[kIOPSTimeToFullChargeKey] as? Int, t > 0 {
            next.timeRemainingMinutes = t
        }
    }

    private func readAppleSmartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0)
        guard kr == kIOReturnSuccess, let dict = props?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private func sanitizePower(_ val: Double?) -> Double? {
        guard let val, val.isFinite, val >= 0, val < 300 else { return nil }
        return val
    }

    private func intValue(_ any: Any?) -> Int? {
        if let n = any as? Int { return n }
        if let n = any as? NSNumber { return n.intValue }
        return nil
    }

    private func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? Double { return n }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    /// IOKit stores negative 64-bit values (such as InstantAmperage and BatteryPower)
    /// as unsigned 64-bit numbers in CFNumber. Convert via two's-complement bitPattern.
    private func signedInt64Value(_ any: Any?) -> Int64? {
        if let u = any as? UInt64 {
            return Int64(bitPattern: u)
        }
        if let s = any as? Int64 {
            return s
        }
        if let n = any as? NSNumber {
            return Int64(bitPattern: n.uint64Value)
        }
        return nil
    }
}

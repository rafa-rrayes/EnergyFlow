import SwiftUI
import AppKit

final class EnergyFlowAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure only one EnergyFlow menu bar instance runs at a time
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let others = running.filter { $0 != NSRunningApplication.current }
            if !others.isEmpty {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

@main
struct EnergyFlowApp: App {
    @NSApplicationDelegateAdaptor(EnergyFlowAppDelegate.self) private var appDelegate
    @StateObject private var monitor = PowerMonitor()
    @AppStorage("menuBarDisplayMode") private var displayModeRaw: String = MenuBarDisplayMode.iconOnly.rawValue

    private var displayMode: Binding<MenuBarDisplayMode> {
        Binding(
            get: { MenuBarDisplayMode(rawValue: displayModeRaw) ?? .iconOnly },
            set: { displayModeRaw = $0.rawValue }
        )
    }

    var body: some Scene {
        MenuBarExtra {
            EnergyFlowPopoverView(monitor: monitor, displayMode: displayMode)
        } label: {
            MenuBarIconView(
                metrics: monitor.metrics,
                displayMode: displayMode.wrappedValue
            )
        }
        .menuBarExtraStyle(.window)
    }
}

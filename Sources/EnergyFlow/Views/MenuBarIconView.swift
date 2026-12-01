import SwiftUI
import AppKit

/// Caches rendered menu bar battery template images so the menu bar does not
/// re-rasterize CoreGraphics paths every second when percentage and charging state are unchanged.
private final class MenuBarBatteryImageCache {
    struct Key: Hashable {
        let level: Int
        let showBolt: Bool
        let hasBattery: Bool
    }

    static let shared = MenuBarBatteryImageCache()
    private var cache: [Key: NSImage] = [:]

    func image(level: Int, showBolt: Bool, hasBattery: Bool) -> NSImage {
        let clamped = max(0, min(100, level))
        let key = Key(level: clamped, showBolt: showBolt, hasBattery: hasBattery)
        if let existing = cache[key] {
            return existing
        }

        let image = hasBattery
            ? Self.renderBatteryImage(level: clamped, showBolt: showBolt)
            : Self.renderDesktopPowerImage()

        if cache.count > 64 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = image
        return image
    }

    private static func renderDesktopPowerImage() -> NSImage {
        let size = NSSize(width: 14, height: 15.5)
        let image = NSImage(size: size, flipped: false) { _ in
            let bx: CGFloat = 4.0
            let by = size.height / 2.0
            let bolt = NSBezierPath()
            bolt.move(to: NSPoint(x: bx + 3.8, y: by + 5.5))
            bolt.line(to: NSPoint(x: bx + 0.0, y: by - 0.3))
            bolt.line(to: NSPoint(x: bx + 2.8, y: by - 0.3))
            bolt.line(to: NSPoint(x: bx + 1.8, y: by - 5.5))
            bolt.line(to: NSPoint(x: bx + 5.7, y: by + 0.4))
            bolt.line(to: NSPoint(x: bx + 2.9, y: by + 0.4))
            bolt.close()
            NSColor.labelColor.setFill()
            bolt.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func renderBatteryImage(level: Int, showBolt: Bool) -> NSImage {
        let bodyWidth: CGFloat = 27.5
        let bodyHeight: CGFloat = 14.0
        let capWidth: CGFloat = 1.8
        let capGap: CGFloat = 1.0
        let boltExtra: CGFloat = showBolt ? 7.5 : 0.0
        let totalWidth = boltExtra + bodyWidth + capGap + capWidth + 1.0
        let totalHeight: CGFloat = 15.5

        let size = NSSize(width: totalWidth, height: totalHeight)
        let image = NSImage(size: size, flipped: false) { _ in
            // 0. Optional compact charging bolt on the left of the battery pill
            if showBolt {
                let bx: CGFloat = 0.5
                let by = totalHeight / 2.0
                let bolt = NSBezierPath()
                bolt.move(to: NSPoint(x: bx + 3.6, y: by + 5.0))
                bolt.line(to: NSPoint(x: bx + 0.2, y: by - 0.3))
                bolt.line(to: NSPoint(x: bx + 2.7, y: by - 0.3))
                bolt.line(to: NSPoint(x: bx + 1.8, y: by - 5.0))
                bolt.line(to: NSPoint(x: bx + 5.3, y: by + 0.4))
                bolt.line(to: NSPoint(x: bx + 2.8, y: by + 0.4))
                bolt.close()
                NSColor.labelColor.setFill()
                bolt.fill()
            }

            let bodyX: CGFloat = boltExtra + 0.5
            let bodyY = (totalHeight - bodyHeight) / 2.0
            let bodyRect = NSRect(x: bodyX, y: bodyY, width: bodyWidth, height: bodyHeight)
            let cornerRadius: CGFloat = 4.0
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: cornerRadius, yRadius: cornerRadius)

            // 1. Translucent pill body (matches built-in macOS battery background)
            NSColor.labelColor.withAlphaComponent(0.42).setFill()
            bodyPath.fill()

            // 2. Full-bleed proportional charge fill clipped inside the pill
            let fraction = CGFloat(level) / 100.0
            if fraction > 0 {
                NSGraphicsContext.saveGraphicsState()
                bodyPath.addClip()
                let fillWidth = max(2.0, bodyWidth * fraction)
                let fillRect = NSRect(x: bodyRect.minX, y: bodyRect.minY, width: fillWidth, height: bodyHeight)
                NSColor.labelColor.setFill()
                NSBezierPath(rect: fillRect).fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            // 3. Subtle crisp border matching native macOS battery edge
            bodyPath.lineWidth = 0.6
            NSColor.labelColor.withAlphaComponent(0.28).setStroke()
            bodyPath.stroke()

            // 4. Right positive terminal nub
            let capHeight: CGFloat = 4.6
            let capRect = NSRect(
                x: bodyRect.maxX + capGap,
                y: (totalHeight - capHeight) / 2.0,
                width: capWidth,
                height: capHeight
            )
            let capPath = NSBezierPath(roundedRect: capRect, xRadius: 0.9, yRadius: 0.9)
            NSColor.labelColor.withAlphaComponent(fraction >= 0.99 ? 0.9 : 0.45).setFill()
            capPath.fill()

            // 5. Percentage text knocked out cleanly inside the pill
            let text = "\(level)"
            let fontSize: CGFloat = level == 100 ? 9.2 : 10.6
            let baseFont = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            let roundedFont: NSFont
            if let desc = baseFont.fontDescriptor.withDesign(.rounded) {
                roundedFont = NSFont(descriptor: desc, size: fontSize) ?? baseFont
            } else {
                roundedFont = baseFont
            }

            let attrs: [NSAttributedString.Key: Any] = [
                .font: roundedFont,
                .foregroundColor: NSColor.black,
                .kern: level == 100 ? -0.45 : -0.2
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            let textOrigin = NSPoint(
                x: bodyRect.midX - textSize.width / 2.0,
                y: bodyRect.midY - textSize.height / 2.0 + 0.25
            )

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            attrStr.draw(at: textOrigin)
            NSGraphicsContext.restoreGraphicsState()

            return true
        }

        image.isTemplate = true
        return image
    }
}

/// Renders a macOS-native filled pill battery icon with the battery percentage
/// cleanly knocked out inside the pill, optionally followed by live wattage.
struct MenuBarIconView: View {
    let metrics: PowerMetrics
    let displayMode: MenuBarDisplayMode

    var body: some View {
        HStack(spacing: 4) {
            Image(
                nsImage: MenuBarBatteryImageCache.shared.image(
                    level: metrics.batteryLevel,
                    showBolt: metrics.externalConnected,
                    hasBattery: metrics.hasBattery
                )
            )
            .renderingMode(.template)

            if displayMode == .iconAndWatts {
                Text(formattedWatts)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
            }
        }
    }

    private var formattedWatts: String {
        let w = metrics.netMenuBarWatts
        let prefix = metrics.incomingWatts > 0.3 ? "+" : ""
        if w >= 10 {
            return "\(prefix)\(Int(w.rounded()))W"
        }
        return String(format: "\(prefix)%.1fW", w)
    }
}

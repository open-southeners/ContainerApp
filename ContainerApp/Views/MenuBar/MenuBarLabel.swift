import SwiftUI
import AppKit

/// The menu bar item: the app icon and, while the container system runs, the running
/// container count, a CPU sparkline, and the memory and disk space in use.
///
/// Menu bar labels only reliably draw one image and text, so the readout is rendered
/// into a single template image; the menu bar tints it for light and dark like any
/// system icon.
struct MenuBarLabel: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if model.systemStatus == .running {
            Image(nsImage: Self.render(
                runningCount: model.runningContainers.count,
                cpu: model.systemStatsHistory.cpuPercents,
                cpuScale: model.systemStatsHistory.cpuScale,
                memoryBytes: model.systemStatsHistory.memoryBytes,
                diskBytes: model.diskUsage.map { UInt64(clamping: $0.totalBytes) }
            ))
        } else {
            Image(nsImage: Self.icon)
        }
    }

    /// The app icon as an 18 pt template image.
    @MainActor
    static var icon: NSImage {
        let image = (NSImage(named: "TopBarIcon")?.copy() as? NSImage) ?? NSImage(
            systemSymbolName: "shippingbox", accessibilityDescription: "Container"
        ) ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }

    @MainActor
    static func render(
        runningCount: Int, cpu: [Double], cpuScale: Double, memoryBytes: UInt64, diskBytes: UInt64? = nil
    ) -> NSImage {
        let content = HStack(spacing: 5) {
            Image(nsImage: icon)
            Text("\(runningCount)")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Sparkline(values: cpu, maximum: cpuScale)
                .stroke(.black, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                .frame(width: 40, height: 14)
            if let diskBytes {
                // Two short lines, RAM over disk, to fit the menu bar's height.
                Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 0) {
                    GridRow {
                        Text("RAM").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                        Text(StatsFormat.bytes(memoryBytes))
                    }
                    GridRow {
                        Text("DISK").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                        Text(StatsFormat.diskBytes(diskBytes))
                    }
                }
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
            } else {
                Text("RAM")
                    .font(.system(size: 9, weight: .medium))
                    .opacity(0.6)
                Text(StatsFormat.bytes(memoryBytes))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.black)
        .frame(height: 22)

        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? icon
        image.isTemplate = true
        image.accessibilityDescription = "\(runningCount) running, \(StatsFormat.bytes(memoryBytes)) memory"
            + (diskBytes.map { ", \(StatsFormat.diskBytes($0)) disk" } ?? "")
        return image
    }
}

/// A line through `values`, with `maximum` at the top; the menu bar passes the same
/// scale as the popover's CPU grid so the two read alike.
struct Sparkline: Shape {
    let values: [Double]
    var maximum: Double = 100

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - 0.5))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
            return path
        }
        let peak = max(maximum, 1)
        let step = rect.width / CGFloat(values.count - 1)
        for (index, value) in values.enumerated() {
            let point = CGPoint(
                x: rect.minX + CGFloat(index) * step,
                y: rect.maxY - 0.5 - CGFloat(min(value, peak) / peak) * (rect.height - 1)
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

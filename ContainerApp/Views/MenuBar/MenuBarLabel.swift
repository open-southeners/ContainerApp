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
    static let icon: NSImage = {
        let image = (NSImage(named: "TopBarIcon")?.copy() as? NSImage) ?? NSImage(
            systemSymbolName: "shippingbox", accessibilityDescription: "Container"
        ) ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }()

    static let sparklineSize = CGSize(width: 40, height: 14)

    /// Everything the rendered image shows. The live poll calls `render` every 2 s,
    /// mostly with numbers that draw the same pixels, and each new image costs an
    /// off-screen SwiftUI render plus a redraw of the status item.
    struct RenderKey: Equatable {
        let runningCount: Int
        /// Each sample's height in device pixels, as `Sparkline` draws it.
        let sparkline: [Int]
        let memory: String
        let disk: String?
        let scale: CGFloat

        init(runningCount: Int, cpu: [Double], cpuScale: Double, memoryBytes: UInt64, diskBytes: UInt64?, scale: CGFloat) {
            let peak = max(cpuScale, 1)
            let rows = Double(MenuBarLabel.sparklineSize.height - 1) * Double(scale)
            self.runningCount = runningCount
            self.sparkline = cpu.map { Int((min(max($0, 0), peak) / peak * rows).rounded()) }
            self.memory = StatsFormat.bytes(memoryBytes)
            self.disk = diskBytes.map(StatsFormat.diskBytes)
            self.scale = scale
        }
    }

    @MainActor private static var lastRender: (key: RenderKey, image: NSImage)?

    /// The readout as one template image; the same image again while nothing it shows
    /// has changed, so the menu bar isn't redrawn.
    @MainActor
    static func render(
        runningCount: Int, cpu: [Double], cpuScale: Double, memoryBytes: UInt64, diskBytes: UInt64? = nil
    ) -> NSImage {
        let key = RenderKey(
            runningCount: runningCount, cpu: cpu, cpuScale: cpuScale, memoryBytes: memoryBytes,
            diskBytes: diskBytes, scale: NSScreen.main?.backingScaleFactor ?? 2
        )
        if let lastRender, lastRender.key == key { return lastRender.image }

        let content = HStack(spacing: 5) {
            Image(nsImage: icon)
            Text("\(runningCount)")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Sparkline(values: cpu, maximum: cpuScale)
                .stroke(.black, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                .frame(width: sparklineSize.width, height: sparklineSize.height)
            if let disk = key.disk {
                // Two short lines, RAM over disk, to fit the menu bar's height.
                Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 0) {
                    GridRow {
                        Text("RAM").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                        Text(key.memory)
                    }
                    GridRow {
                        Text("DISK").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                        Text(disk)
                    }
                }
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
            } else {
                Text("RAM")
                    .font(.system(size: 9, weight: .medium))
                    .opacity(0.6)
                Text(key.memory)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.black)
        .frame(height: 22)

        let renderer = ImageRenderer(content: content)
        renderer.scale = key.scale
        // The icon is shared: describe a copy of it, not the icon itself.
        let image = renderer.nsImage ?? (icon.copy() as? NSImage) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = "\(runningCount) running, \(key.memory) memory"
            + (key.disk.map { ", \($0) disk" } ?? "")
        lastRender = (key, image)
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

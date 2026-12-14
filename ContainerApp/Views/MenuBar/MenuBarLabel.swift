import SwiftUI
import AppKit

/// What the menu bar item shows beside its icon while the container system runs,
/// chosen in Settings → General → Menu Bar. Every part is on by default.
struct MenuBarReadout: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let runningCount = MenuBarReadout(rawValue: 1 << 0)
    static let cpu = MenuBarReadout(rawValue: 1 << 1)
    static let memory = MenuBarReadout(rawValue: 1 << 2)
    static let disk = MenuBarReadout(rawValue: 1 << 3)
    static let all: MenuBarReadout = [.runningCount, .cpu, .memory, .disk]

    /// UserDefaults key of the parts shown (an `Int` of these flags).
    static let storageKey = "menuBarReadout"
    /// UserDefaults key of "Icon only", which hides the readout but keeps the parts chosen.
    static let iconOnlyKey = "menuBarIconOnly"

    /// The parts to draw: none when the user picked "Icon only".
    static func shown(_ readout: MenuBarReadout, iconOnly: Bool) -> MenuBarReadout {
        iconOnly ? [] : readout
    }
}

/// The menu bar item: the app icon and, while the container system runs, the running
/// container count, a CPU sparkline, and the memory and disk space in use, or only
/// the parts chosen in Settings.
///
/// Menu bar labels only reliably draw one image and text, so the readout is rendered
/// into a single template image; the menu bar tints it for light and dark like any
/// system icon.
struct MenuBarLabel: View {
    @Environment(ContainersViewModel.self) private var model
    @AppStorage(MenuBarReadout.storageKey) private var readout = MenuBarReadout.all
    @AppStorage(MenuBarReadout.iconOnlyKey) private var iconOnly = false

    var body: some View {
        let shown = MenuBarReadout.shown(readout, iconOnly: iconOnly)
        if model.systemStatus == .running, !shown.isEmpty {
            Image(nsImage: Self.render(
                runningCount: model.runningContainers.count,
                cpu: model.systemStatsHistory.cpuPercents,
                cpuScale: model.systemStatsHistory.cpuScale,
                memoryBytes: model.systemStatsHistory.memoryBytes,
                diskBytes: model.diskUsage.map { UInt64(clamping: $0.totalBytes) },
                readout: shown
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
    /// off-screen SwiftUI render plus a redraw of the status item. Parts the readout
    /// hides are left out, so their numbers changing doesn't redraw anything.
    struct RenderKey: Equatable {
        let runningCount: Int?
        /// Each sample's height in device pixels, as `Sparkline` draws it.
        let sparkline: [Int]?
        let memory: String?
        let disk: String?
        let scale: CGFloat

        init(
            runningCount: Int, cpu: [Double], cpuScale: Double, memoryBytes: UInt64, diskBytes: UInt64?,
            readout: MenuBarReadout = .all, scale: CGFloat
        ) {
            let peak = max(cpuScale, 1)
            let rows = Double(MenuBarLabel.sparklineSize.height - 1) * Double(scale)
            self.runningCount = readout.contains(.runningCount) ? runningCount : nil
            self.sparkline = readout.contains(.cpu)
                ? cpu.map { Int((min(max($0, 0), peak) / peak * rows).rounded()) }
                : nil
            self.memory = readout.contains(.memory) ? StatsFormat.bytes(memoryBytes) : nil
            self.disk = readout.contains(.disk) ? diskBytes.map(StatsFormat.diskBytes) : nil
            self.scale = scale
        }

        /// Whether there is nothing to draw beside the icon (every part hidden, or
        /// only the disk chosen before its size is known).
        var isEmpty: Bool {
            runningCount == nil && sparkline == nil && memory == nil && disk == nil
        }
    }

    @MainActor private static var lastRender: (key: RenderKey, image: NSImage)?

    /// The readout as one template image, or the plain icon when it has nothing to
    /// show; the same image again while nothing it shows has changed, so the menu bar
    /// isn't redrawn.
    @MainActor
    static func render(
        runningCount: Int, cpu: [Double], cpuScale: Double, memoryBytes: UInt64, diskBytes: UInt64? = nil,
        readout: MenuBarReadout = .all
    ) -> NSImage {
        let key = RenderKey(
            runningCount: runningCount, cpu: cpu, cpuScale: cpuScale, memoryBytes: memoryBytes,
            diskBytes: diskBytes, readout: readout, scale: NSScreen.main?.backingScaleFactor ?? 2
        )
        if key.isEmpty { return icon }
        if let lastRender, lastRender.key == key { return lastRender.image }

        let content = HStack(spacing: 5) {
            Image(nsImage: icon)
            if let count = key.runningCount {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            if key.sparkline != nil {
                Sparkline(values: cpu, maximum: cpuScale)
                    .stroke(.black, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                    .frame(width: sparklineSize.width, height: sparklineSize.height)
            }
            sizes(memory: key.memory, disk: key.disk)
        }
        .foregroundStyle(.black)
        .frame(height: 22)

        let renderer = ImageRenderer(content: content)
        renderer.scale = key.scale
        // The icon is shared: describe a copy of it, not the icon itself.
        let image = renderer.nsImage ?? (icon.copy() as? NSImage) ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = [
            key.runningCount.map { "\($0) running" },
            key.memory.map { "\($0) memory" },
            key.disk.map { "\($0) disk" },
        ].compactMap { $0 }.joined(separator: ", ")
        lastRender = (key, image)
        return image
    }

    /// Memory and disk space: two short lines, RAM over disk, to fit the menu bar's
    /// height, or one larger line when only one of them is shown.
    @ViewBuilder
    private static func sizes(memory: String?, disk: String?) -> some View {
        switch (memory, disk) {
        case let (memory?, disk?):
            Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 0) {
                GridRow {
                    Text("RAM").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                    Text(memory)
                }
                GridRow {
                    Text("DISK").font(.system(size: 7, weight: .semibold)).opacity(0.6)
                    Text(disk)
                }
            }
            .font(.system(size: 9, weight: .medium))
            .monospacedDigit()
        case let (memory?, nil):
            singleSize(label: "RAM", value: memory)
        case let (nil, disk?):
            singleSize(label: "DISK", value: disk)
        case (nil, nil):
            EmptyView()
        }
    }

    private static func singleSize(label: String, value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .opacity(0.6)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
        }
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

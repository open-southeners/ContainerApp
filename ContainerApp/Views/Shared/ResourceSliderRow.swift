import SwiftUI

/// A settings row with a slider between a minimum and a maximum, the current value on
/// the right and the limits under the slider. `onCommit` runs once the drag ends, so a
/// drag saves one value rather than every step it passes. Give the row a new `id`
/// after the settings reload so it drops its draft and shows the saved value.
struct ResourceSliderRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    let onCommit: (Double) -> Void

    @State private var draft: Double?

    private var shown: Double { draft ?? value }

    /// More steps than this and the slider snaps without drawing a tick per step.
    private static let maximumTicks = 32

    private var binding: Binding<Double> {
        Binding(
            get: { min(max(shown, range.lowerBound), range.upperBound) },
            set: { draft = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }
        )
    }

    @ViewBuilder
    private var slider: some View {
        let label = Text(title)
        let minimum = Text(format(range.lowerBound)).font(.caption).foregroundStyle(.secondary)
        let maximum = Text(format(range.upperBound)).font(.caption).foregroundStyle(.secondary)
        if (range.upperBound - range.lowerBound) / step <= Double(Self.maximumTicks) {
            Slider(
                value: binding, in: range, step: step,
                label: { label }, minimumValueLabel: { minimum }, maximumValueLabel: { maximum },
                onEditingChanged: commit
            )
        } else {
            // Snapped by `binding`, without a tick per step.
            Slider(
                value: binding, in: range,
                label: { label }, minimumValueLabel: { minimum }, maximumValueLabel: { maximum },
                onEditingChanged: commit
            )
        }
    }

    private func commit(_ editing: Bool) {
        guard !editing, let draft, draft != value else { return }
        onCommit(draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(shown))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            slider
                .labelsHidden()
        }
        .accessibilityElement(children: .contain)
    }
}

extension ResourceSliderRow {
    /// A CPU count from 1 to this Mac's cores.
    static func cpus(_ title: String = "CPUs", value: Int, onCommit: @escaping (Int) -> Void) -> ResourceSliderRow {
        ResourceSliderRow(
            title: title,
            value: Double(value),
            range: 1...Double(ContainerSystemSettings.hostCPUCount),
            step: 1,
            format: { "\(Int($0))" },
            onCommit: { onCommit(Int($0)) }
        )
    }

    /// Memory in 256 MB steps, up to this Mac's installed memory.
    static func memory(_ title: String = "Memory", bytes: UInt64, onCommit: @escaping (UInt64) -> Void) -> ResourceSliderRow {
        let step = Double(ContainerSystemSettings.memoryStepBytes)
        return ResourceSliderRow(
            title: title,
            value: Double(bytes),
            range: Double(ContainerSystemSettings.minimumMemoryBytes)...Double(ContainerSystemSettings.maximumMemoryBytes),
            step: step,
            format: { StatsFormat.bytes(UInt64($0)) },
            onCommit: { onCommit(UInt64(($0 / step).rounded()) * ContainerSystemSettings.memoryStepBytes) }
        )
    }
}

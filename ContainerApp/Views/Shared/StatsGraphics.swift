import SwiftUI

// MARK: - Palette

/// Colours of the stats graphics, one per kind of value.
enum StatsPalette {
    static let cpu = Color(red: 0x37 / 255, green: 0x8A / 255, blue: 0xDD / 255)
    static let memory = Color(red: 0x7F / 255, green: 0x77 / 255, blue: 0xDD / 255)
    static let disk = Color(red: 0xC9 / 255, green: 0x8A / 255, blue: 0x1E / 255)
    static let inbound = Color(red: 0x1D / 255, green: 0x9E / 255, blue: 0x75 / 255)
    static let outbound = Color(red: 0xD8 / 255, green: 0x5A / 255, blue: 0x30 / 255)
    /// Unlit dots, ring and bar tracks.
    static let track = Color.primary.opacity(0.13)
}

// MARK: - Scale

enum StatsScale {
    /// The CPU value a graph treats as full height: the smallest of 10, 25, 50 and 100
    /// that leaves the peak a quarter of headroom, so a quiet system still shows its
    /// shape without a little noise filling the graph. The menu bar line, the popover
    /// grid and the widgets all use it, so they read alike.
    nonisolated static func cpu(for values: some Collection<Double>) -> Double {
        let peak = values.max() ?? 0
        return [10, 25, 50].first { peak * 1.25 <= $0 } ?? 100
    }
}

// MARK: - Dot matrix

/// A grid of small squares, one column per sample with the newest on the right.
/// Each column lights from the bottom up to its value's share of `maximum`.
struct DotMatrixGraph: View {
    /// Values from 0 to `maximum`, oldest first. Only the newest `columns` are drawn;
    /// with fewer, the grid fills from the right.
    let values: [Double]
    /// The value of a full column.
    var maximum: Double = 100
    var columns = 30
    var rows = 8
    var color: Color = StatsPalette.cpu
    var dotSize: CGFloat = 4
    var spacing: CGFloat = 2

    private var width: CGFloat { CGFloat(columns) * dotSize + CGFloat(columns - 1) * spacing }
    private var height: CGFloat { CGFloat(rows) * dotSize + CGFloat(rows - 1) * spacing }

    var body: some View {
        let shown = Array(values.suffix(columns))
        let offset = columns - shown.count
        Canvas { context, _ in
            for column in 0..<columns {
                let index = column - offset
                let value = index >= 0 ? shown[index] : 0
                let lit = index >= 0 ? Self.litRows(for: value, rows: rows, maximum: maximum) : 0
                let x = CGFloat(column) * (dotSize + spacing)
                for row in 0..<rows {
                    // Row 0 is the bottom.
                    let y = height - dotSize - CGFloat(row) * (dotSize + spacing)
                    let rect = CGRect(x: x, y: y, width: dotSize, height: dotSize)
                    let path = Path(roundedRect: rect, cornerRadius: 1)
                    context.fill(path, with: .color(row < lit ? color : StatsPalette.track))
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    /// Rows lit for `value` (0–`maximum`): rounded, and at least one for anything that
    /// shows as 1% or more, so a column agrees with the rounded percentage printed beside it.
    nonisolated static func litRows(for value: Double, rows: Int, maximum: Double = 100) -> Int {
        guard value >= 0.5, maximum > 0 else { return 0 }
        let lit = Int((value / maximum * Double(rows)).rounded())
        return min(rows, max(1, lit))
    }
}

// MARK: - Ring

/// A circular gauge: a track with a rounded arc for `fraction`, a value in the middle
/// and a caption under it.
struct RingGauge: View {
    /// 0 to 1.
    let fraction: Double
    let value: String
    let caption: String
    var color: Color = StatsPalette.cpu
    var size: CGFloat = 92
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .stroke(StatsPalette.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
            VStack(spacing: 0) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption) \(value)")
    }
}

// MARK: - Bar

/// A thin capsule bar filled to `fraction`, optionally over a paler fill to
/// `underFraction` (the disk bar: the drive's used space, with the container system's
/// share of it in full colour).
struct CapsuleBar: View {
    /// 0 to 1.
    let fraction: Double
    var color: Color = StatsPalette.cpu
    var height: CGFloat = 5
    /// 0 to 1, drawn in a paler `color` behind `fraction`.
    var underFraction: Double? = nil

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(StatsPalette.track)
                if let underFraction {
                    Capsule()
                        .fill(color.opacity(0.35))
                        .frame(width: geometry.size.width * max(0, min(1, underFraction)))
                        .animation(.easeOut(duration: 0.3), value: underFraction)
                }
                Capsule()
                    .fill(color)
                    .frame(width: geometry.size.width * max(0, min(1, fraction)))
                    .animation(.easeOut(duration: 0.3), value: fraction)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Card

/// A rounded card with a small icon-and-title header, used by the Stats view and the
/// menu bar popover.
struct StatCard<Content: View, Accessory: View>: View {
    let title: String
    let systemImage: String
    /// Stretch to the height offered, so cards in a grid row match.
    var fillsHeight = false
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                accessory
            }
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .statCardBackground()
    }
}

extension StatCard where Accessory == EmptyView {
    init(title: String, systemImage: String, fillsHeight: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.fillsHeight = fillsHeight
        self.accessory = EmptyView()
        self.content = content()
    }
}

extension View {
    /// The card surface: a faint fill with a hairline border and 12 pt corners.
    func statCardBackground() -> some View {
        background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5)
        )
    }
}

// MARK: - Formatting

enum StatsFormat {
    /// e.g. "384.5 MB"; "0 B" rather than the formatter's "Zero KB".
    static func bytes(_ value: UInt64) -> String {
        format(Int64(clamping: value))
    }

    /// Disk space the way Finder counts it (1 GB = 10⁹ bytes), e.g. "14.2 GB".
    static func diskBytes(_ value: UInt64) -> String {
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    /// e.g. "12 KB/s"; "0 B/s" for nil or zero.
    static func rate(_ bytesPerSecond: Double?) -> String {
        format(Int64(max(0, bytesPerSecond ?? 0).rounded())) + "/s"
    }

    private static func format(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int(value.rounded()))%"
    }
}

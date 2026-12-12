import SwiftUI

/// A detail panel header button that switches the view below; the selected one is
/// highlighted. Used by the container and image detail panels.
struct DetailViewButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    var iconOnly = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DetailButtonLabel(title: title, systemImage: systemImage, iconOnly: iconOnly)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .background(
                    isSelected ? Color.accentColor.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A detail panel header action (Shell, Stop, Delete, …).
struct DetailActionButton: View {
    let title: String
    let systemImage: String
    var role: ButtonRole?
    var iconOnly = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            DetailButtonLabel(title: title, systemImage: systemImage, iconOnly: iconOnly)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}

/// The icon and title, or the icon alone when the header is narrow.
struct DetailButtonLabel: View {
    let title: String
    let systemImage: String
    let iconOnly: Bool

    var body: some View {
        if iconOnly {
            Label(title, systemImage: systemImage).labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

/// One status shown beside a detail panel's title: a container's state, In Use,
/// Built-in, Update Available.
struct StatusBadge: Identifiable {
    let title: String
    let systemImage: String
    let color: Color
    /// The tooltip; the title when nil.
    var help: String?

    var id: String { title }
}

/// A detail panel's status badges. One badge shows its label; several overlap as
/// coloured icon circles and fan out into labels while the pointer is over them,
/// drawn over the header so nothing beside them moves.
struct BadgeStack: View {
    let badges: [StatusBadge]

    @State private var isOverStack: Bool
    @State private var isOverLabels = false

    /// - Parameter startsExpanded: fans the badges out from the start, for snapshots.
    init(badges: [StatusBadge], startsExpanded: Bool = false) {
        self.badges = badges
        _isOverStack = State(initialValue: startsExpanded)
    }

    private var isExpanded: Bool { isOverStack || isOverLabels }

    var body: some View {
        if badges.count == 1, let badge = badges.first {
            BadgeCapsule(badge: badge)
        } else if !badges.isEmpty {
            HStack(spacing: -7) {
                ForEach(badges) { badge in
                    BadgeCircle(badge: badge)
                }
            }
            .contentShape(Rectangle())
            .onHover { isOverStack = $0 }
            .overlay(alignment: .leading) {
                if isExpanded {
                    HStack(spacing: 4) {
                        ForEach(badges) { BadgeCapsule(badge: $0) }
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onHover { isOverLabels = $0 }
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                }
            }
            .animation(.snappy(duration: 0.18), value: isExpanded)
            // Over the header's later views (spacer and buttons) while fanned out.
            .zIndex(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(badges.map(\.title).joined(separator: ", "))
        }
    }
}

/// A badge as a labelled capsule, opaque so it can cover what's under it.
private struct BadgeCapsule: View {
    let badge: StatusBadge

    var body: some View {
        Label(badge.title, systemImage: badge.systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(badge.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(badge.color.opacity(0.15), in: Capsule())
            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay(Capsule().strokeBorder(badge.color.opacity(0.4), lineWidth: 1))
            .fixedSize()
            .help(badge.help ?? badge.title)
    }
}

/// A badge collapsed to its icon in a circle, ringed so overlapping circles stay apart.
private struct BadgeCircle: View {
    let badge: StatusBadge

    var body: some View {
        Image(systemName: Self.glyph(for: badge.systemImage))
            .font(.caption2.weight(.bold))
            .foregroundStyle(badge.color)
            .frame(width: 22, height: 22)
            .background(badge.color.opacity(0.15), in: Circle())
            .background(Color(nsColor: .windowBackgroundColor), in: Circle())
            .overlay(Circle().strokeBorder(badge.color.opacity(0.4), lineWidth: 1))
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
    }

    /// The symbol without its own circle (`play.circle.fill` → `play.fill`), since the
    /// badge already draws one.
    static func glyph(for symbol: String) -> String {
        for suffix in [".circle.fill", ".circle"] where symbol.hasSuffix(suffix) {
            let base = String(symbol.dropLast(suffix.count))
            for candidate in [base + ".fill", base] where NSImage(systemSymbolName: candidate, accessibilityDescription: nil) != nil {
                return candidate
            }
        }
        return symbol
    }
}

extension StatusBadge {
    static let inUse = StatusBadge(title: "In Use", systemImage: "checkmark.circle.fill", color: .green)

    static func updateAvailable(help: String) -> StatusBadge {
        StatusBadge(title: "Update Available", systemImage: "arrow.down.circle.fill", color: .blue, help: help)
    }
}

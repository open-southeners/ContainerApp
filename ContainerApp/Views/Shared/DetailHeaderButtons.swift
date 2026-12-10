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

/// A coloured capsule beside a detail panel's title: a container's state, an
/// image's tag, In Use, Built-in.
struct DetailBadge: View {
    let title: String
    var systemImage: String?
    let color: Color

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.15), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.4), lineWidth: 1))
        .fixedSize()
    }
}

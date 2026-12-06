import SwiftUI

/// Banner with the result of the most recent prune, dismissible.
struct PruneSummaryBanner: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if let summary = model.pruneSummary {
            InfoBanner(text: summary, dismissLabel: "Dismiss prune result") {
                model.pruneSummary = nil
            }
        }
    }
}

/// Banner with the result of the most recent pull, tag, push, save or load.
struct ImageResultBanner: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if let result = model.imageActionResult {
            InfoBanner(text: result, dismissLabel: "Dismiss image result") {
                model.imageActionResult = nil
            }
        }
    }
}

/// A blue, dismissible one-line notice above a page's table.
struct InfoBanner: View {
    let text: String
    let dismissLabel: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .imageScale(.small)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dismissLabel)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.blue.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal)
        .padding(.top, 8)
    }
}

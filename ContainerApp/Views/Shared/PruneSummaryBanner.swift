import SwiftUI

/// The result of the last prune ("Deleted 2 containers and freed 4.6 GB"), until dismissed.
struct PruneSummaryBanner: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if let summary = model.pruneSummary {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.blue)
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    model.pruneSummary = nil
                } label: {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss prune result")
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
}

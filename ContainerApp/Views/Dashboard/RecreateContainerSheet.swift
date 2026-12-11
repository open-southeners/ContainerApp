import SwiftUI

/// Recreates a container with the newest image for its reference: says what will
/// change, offers to pull the image first, then shows each step. Stays open with
/// the reason when it fails.
struct RecreateContainerSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let container: ContainerSummary

    @State private var pullFirst: Bool
    @State private var task: Task<Void, Never>?
    @State private var error: String?

    init(container: ContainerSummary, freshness: ContainerImageFreshness, canPull: Bool) {
        self.container = container
        // Already pulled: recreate from what this Mac has; otherwise get the newest first.
        _pullFirst = State(initialValue: canPull && freshness != .newerImagePulled)
        self.canPull = canPull
        self.freshness = freshness
    }

    private let canPull: Bool
    private let freshness: ContainerImageFreshness

    private var recreation: ContainerRecreation? {
        model.containerRecreation.flatMap { $0.id == container.id ? $0 : nil }
    }

    private var isWorking: Bool { task != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recreate “\(container.name)”")
                        .font(.headline)
                    Text(summary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if canPull {
                Toggle("Pull \(container.image) from its registry first", isOn: $pullFirst)
                    .disabled(isWorking)
            }

            Text("""
                It keeps its name, command, environment, ports, volumes, networks and resources\
                \(container.state == .running ? ", and starts again" : ""). Files written inside it \
                outside its volumes are lost, as with any new container.
                """)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let recreation {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(recreation.phase.rawValue + "…")
                    }
                    if recreation.phase == .pulling, let progress = recreation.progress {
                        if let fraction = progress.fraction {
                            ProgressView(value: fraction)
                        }
                        if let detail = progress.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }

            if let error {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    task?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                // Once the old container is being replaced it has to finish.
                .disabled(isWorking && recreation?.phase != .pulling)

                Button("Recreate", action: recreate)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking || (model.containerRecreation != nil && recreation == nil))
            }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(isWorking)
    }

    private var summary: String {
        switch freshness {
        case .newerImagePulled:
            "A newer \(container.image) was pulled or built after this container was created. Recreating it switches to that image."
        case .updateAvailable:
            "Its registry has a newer \(container.image). Recreating it pulls that image and switches to it."
        case .current:
            canPull
                ? "It's on the newest \(container.image) this Mac knows of. Recreating it pulls the image again in case there's a newer one."
                : "It's created again from \(container.image) as this Mac has it."
        }
    }

    private func recreate() {
        error = nil
        task = Task {
            let failure = await model.recreate(container, pullFirst: canPull && pullFirst)
            task = nil
            if Task.isCancelled { return }
            if let failure {
                error = failure
            } else {
                dismiss()
            }
        }
    }
}

/// The small icon beside a container's name when a newer image is known for it.
struct ImageFreshnessIcon: View {
    let freshness: ContainerImageFreshness

    var body: some View {
        switch freshness {
        case .current:
            EmptyView()
        case .newerImagePulled:
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(.orange)
                .help("A newer image was pulled after this container was created: recreate it to use it")
                .accessibilityLabel("Newer image pulled")
        case .updateAvailable:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
                .help("The registry has a newer image: recreate the container to pull and use it")
                .accessibilityLabel("Image update available")
        }
    }
}

import SwiftUI

/// Environment view: the container's environment variables as a Name/Value table.
/// Read-only for now; its own view so it can become editable later. The details
/// come from `inspect`, which the detail panel loads.
struct ContainerEnvironmentView: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    /// Details only when they belong to this container (selection may be changing).
    private var details: ContainerDetails? {
        guard let inspection = model.inspection,
              model.selectedContainerID == container.id else { return nil }
        return inspection.details
    }

    var body: some View {
        EnvironmentVariablesView(
            variables: details?.environment,
            emptyDescription: "This container's process has no environment variables set."
        ) {
            await model.inspect(container)
        }
    }
}

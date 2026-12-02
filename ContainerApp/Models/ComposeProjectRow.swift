import Foundation

/// One row of the compose projects table: a project plus the service counts its
/// Status and Services columns show, worked out up front so those columns can sort.
struct ComposeProjectRow: Identifiable, Hashable, Sendable {
    let project: ComposeProject
    /// Services whose container is running; `-1` when the compose file is missing.
    let runningCount: Int
    /// Services declared in the compose file; `0` when the file is missing.
    let serviceCount: Int
    /// Another registered project derives the same project name.
    let hasDuplicateName: Bool

    var id: String { project.id }
    var name: String { project.displayName }
    var path: String { project.fileURL.path }

    /// Order of the Status column: missing file, duplicate name, nothing running,
    /// some running, all running.
    var statusRank: Int {
        if project.isMissing { return 0 }
        if hasDuplicateName { return 1 }
        if runningCount == 0 { return 2 }
        if runningCount < serviceCount { return 3 }
        return 4
    }
}

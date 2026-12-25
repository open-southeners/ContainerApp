import AppKit
import SwiftUI

/// The System page: the running container system's services, folders, kernel and
/// properties, and a viewer for its own log (`container system logs`).
struct SystemPageView: View {
    @Environment(ContainersViewModel.self) private var model

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case logs = "Logs"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .overview

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.vertical, 10)

            Divider()

            switch tab {
            case .overview: SystemOverview()
            case .logs: SystemLogView()
            }
        }
        .navigationTitle("System")
    }
}

private struct SystemOverview: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        Form {
            Section("Container system") {
                LabeledContent("Status", value: model.systemStatus.displayName)
                if let info = model.systemInfo {
                    LabeledContent("Services", value: "\(info.servicesVersion) (\(info.servicesBuild), \(info.servicesCommit))")
                    folderRow("Installed in", info.installRoot)
                    folderRow("Data", info.appRoot)
                }
                if let error = model.systemInfoError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if model.systemStatus != .running {
                    Text("Start the container system to see its details. Its log is under Logs either way.")
                        .foregroundStyle(.secondary)
                }
            }

            if let info = model.systemInfo {
                Section("Kernel") {
                    LabeledContent("Version", value: info.kernelVersion ?? "Unknown")
                    if let file = info.kernelFile {
                        LabeledContent("File") {
                            HStack {
                                Text(ImageBuildDraft.displayPath(file))
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                revealButton(file)
                            }
                        }
                    } else {
                        Text("No default kernel is installed. Run container system kernel set --recommended.")
                            .foregroundStyle(.secondary)
                    }
                    if !info.kernelArguments.isEmpty {
                        LabeledContent("Boot arguments") {
                            Text(info.kernelArguments.joined(separator: " "))
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }

                Section {
                    Text(info.properties)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } header: {
                    HStack {
                        Text("Properties")
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(info.properties, forType: .string)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy the properties")
                    }
                } footer: {
                    Text("What the running system uses, like container system property list. Change them under Settings → System.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: model.systemStatus) { await model.loadSystemInfo() }
    }

    private func folderRow(_ title: String, _ url: URL) -> some View {
        LabeledContent(title) {
            HStack {
                Text(ImageBuildDraft.displayPath(url))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                revealButton(url)
            }
        }
    }

    private func revealButton(_ url: URL) -> some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
            Image(systemName: "arrow.right.circle")
        }
        .buttonStyle(.borderless)
        .help("Show in Finder")
    }
}

private struct SystemLogView: View {
    @Environment(ContainersViewModel.self) private var model
    @State private var errorsOnly = false
    @State private var showsClosedConnections = false
    @State private var search = ""

    private var entries: [SystemLogEntry] {
        model.systemLogEntries.reversed().filter { entry in
            (showsClosedConnections || !entry.isClosedConnection)
                && (!errorsOnly || entry.isError)
                && (search.isEmpty || entry.message.localizedCaseInsensitiveContains(search)
                    || entry.process.localizedCaseInsensitiveContains(search))
        }
    }

    private var emptyDescription: String {
        let hidesSome = !showsClosedConnections && model.systemLogEntries.contains(where: \.isClosedConnection)
        return "The container services logged nothing\(hidesSome ? " but closed connections" : "") in this period\(errorsOnly ? " at error level" : "")."
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Period", selection: $model.systemLogWindow) {
                    ForEach(SystemLogWindow.allCases) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Toggle("Errors only", isOn: $errorsOnly)
                    .toggleStyle(.checkbox)
                Toggle("Closed connections", isOn: $showsClosedConnections)
                    .toggleStyle(.checkbox)
                    .help("Show \u{201C}Connection invalid\u{201D} lines. The container services log them as errors when a client disconnects, usually after its request was answered.")
                TextField("Filter", text: $search, prompt: Text("Filter"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                Spacer()
                if model.isLoadingSystemLogs {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await model.loadSystemLogs() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoadingSystemLogs)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if let error = model.systemLogError {
                ErrorBannerView(message: error) { model.systemLogError = nil }
            }

            if entries.isEmpty, !model.isLoadingSystemLogs {
                ContentUnavailableView(
                    "No Log Entries", systemImage: "doc.text",
                    description: Text(emptyDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(entries) {
                    TableColumn("Time") { entry in
                        Text(entry.date.map { $0.formatted(date: .omitted, time: .standard) } ?? "")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 70, ideal: 80, max: 100)
                    TableColumn("Service") { entry in
                        Text(entry.process).foregroundStyle(.secondary)
                    }
                    .width(min: 100, ideal: 170, max: 240)
                    TableColumn("Message") { entry in
                        Text(entry.message)
                            .foregroundStyle(entry.isError ? .red : .primary)
                            .textSelection(.enabled)
                            .help(entry.category.isEmpty ? entry.level : "\(entry.level) · \(entry.category)")
                    }
                }
            }
        }
        .task(id: model.systemLogWindow) { await model.loadSystemLogs() }
    }
}

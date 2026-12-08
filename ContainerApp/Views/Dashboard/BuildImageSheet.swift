import AppKit
import SwiftUI

// MARK: - Build sheet

/// Builds an image from a Dockerfile, like `container build`: the form first, then the
/// build's output while it runs. Hiding the sheet leaves the build running; the Images
/// page shows it in `ImageBuildBanner`.
struct BuildImageSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let build = model.imageBuild {
            VStack(alignment: .leading, spacing: 14) {
                BuildOutputView(build: build, dismiss: { dismiss() })
            }
            .padding(20)
            .frame(width: 640)
        } else {
            BuildImageForm(dismiss: { dismiss() })
                .frame(width: 640, height: 680)
        }
    }
}

// MARK: - Form

private struct BuildImageForm: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    let dismiss: () -> Void

    /// What the chosen Dockerfile holds, read whenever it changes.
    @State private var summary: DockerfileSummary?
    /// The row the − buttons remove: the last one clicked or typed in.
    @State private var selectedRow: UUID?
    @FocusState private var focus: RowFocus?

    private var hasSSHAgent: Bool {
        !(ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]?.isEmpty ?? true)
    }

    var body: some View {
        @Bindable var model = model
        let request = model.buildDraft.request()

        VStack(spacing: 0) {
            header
            Divider()
            Form {
                sourceSection
                imageSection
                buildArgumentsSection
                labelsSection
                secretsSection
                optionsSection
            }
            .formStyle(.grouped)
            Divider()
            footer(request: request)
        }
        .task(id: model.buildDraft.dockerfileURL()) { await readDockerfile() }
        .task { if model.systemSettings == nil { await model.loadSystemSettings() } }
        .onChange(of: focus) { _, focused in
            if let focused { selectedRow = focused.row }
        }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "hammer.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("Build Image").font(.headline)
                Text("Builds a Dockerfile with BuildKit, like container build, and adds the image to this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func footer(request: Result<ImageBuildRequest, ImageBuildDraftError>) -> some View {
        let canBuild = (try? request.get()) != nil && model.systemStatus == .running
        return HStack(spacing: 10) {
            Group {
                if model.systemStatus != .running {
                    Label("Start the container system to build.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if case .failure(let error) = request, !model.buildDraft.contextPath.isEmpty {
                    Label(error.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if let summary, summary.sizeBytes >= ContainerAPIRuntime.maxDockerfileBytes {
                    Label("The builder refuses Dockerfiles of 16 KB or more (apple/container#735).",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Cancel", role: .cancel, action: dismiss)
                .keyboardShortcut(.cancelAction)
            Button("Build", action: build)
                .keyboardShortcut(.defaultAction)
                .disabled(!canBuild)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Sections

    @ViewBuilder private var sourceSection: some View {
        @Bindable var model = model
        Section {
            LabeledContent("Build folder") {
                HStack {
                    TextField("Build folder", text: $model.buildDraft.contextPath,
                              prompt: Text("The folder COPY and ADD read from"))
                        .labelsHidden()
                        .truncationMode(.head)
                    Button("Choose…") { chooseContext() }
                }
            }
            LabeledContent("Dockerfile") {
                HStack {
                    TextField("Dockerfile", text: $model.buildDraft.dockerfilePath,
                              prompt: Text("Dockerfile in the build folder"))
                        .labelsHidden()
                        .truncationMode(.head)
                    Button("Choose…") { chooseDockerfile() }
                }
            }
            if let summary, !summary.stages.isEmpty {
                LabeledContent("Base images") {
                    Text(summary.baseImages.joined(separator: ", "))
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Stages") {
                    Text(stagesText(summary))
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Source")
        }
    }

    @ViewBuilder private var imageSection: some View {
        @Bindable var model = model
        Section {
            TextField("Name", text: $model.buildDraft.tag, prompt: Text("myapp:latest"))
                .onSubmit(build)
            LabeledContent("Platforms") {
                HStack(spacing: 16) {
                    Toggle("arm64 (this Mac)", isOn: $model.buildDraft.buildForARM64)
                    Toggle("amd64 (Intel)", isOn: $model.buildDraft.buildForAMD64)
                }
                .toggleStyle(.checkbox)
            }
            Picker("Target stage", selection: $model.buildDraft.target) {
                Text("The last stage").tag("")
                ForEach(targetChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .disabled(targetChoices.isEmpty)
        } header: {
            Text("Image")
        } footer: {
            if targetChoices.isEmpty, summary != nil {
                Text("Name a stage with FROM … AS <name> to build only up to it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        Section {
            KeyValueRows(
                entries: $model.buildDraft.otherTags,
                keyPrompt: "myapp:1.0", valuePrompt: nil,
                emptyText: "No other names",
                selectedRow: $selectedRow, focus: $focus
            )
        } header: {
            Text("Other names")
        } footer: {
            Text("The image is also tagged with each of these.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buildArgumentsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.buildDraft.buildArgs,
                keyPrompt: "NAME", valuePrompt: { key in
                    guard let argument = summary?.argument(named: key) else { return "value" }
                    return argument.defaultValue.map { "\($0) (default)" } ?? "No default"
                },
                emptyText: "No build arguments",
                selectedRow: $selectedRow, focus: $focus,
                suggestions: unusedArguments.map { argument in
                    KeyValueRows.Suggestion(
                        title: argument.defaultValue.map { "\(argument.name) = \($0)" } ?? argument.name,
                        entry: KeyValueEntry(key: argument.name, value: argument.defaultValue ?? "")
                    )
                },
                suggestionsTitle: "Add from Dockerfile"
            )
        } header: {
            Text("Build arguments")
        } footer: {
            Text("Values for the Dockerfile's ARG instructions. A blank value keeps its default.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var labelsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.buildDraft.labels,
                keyPrompt: "org.opencontainers.image.version", valuePrompt: { _ in "value" },
                emptyText: "No labels",
                selectedRow: $selectedRow, focus: $focus,
                suggestions: ["org.opencontainers.image.version", "org.opencontainers.image.source",
                              "org.opencontainers.image.description", "org.opencontainers.image.licenses"]
                    .filter { key in !model.buildDraft.labels.contains { $0.key == key } }
                    .map { KeyValueRows.Suggestion(title: $0, entry: KeyValueEntry(key: $0)) },
                suggestionsTitle: "Common labels"
            )
        } header: {
            Text("Labels")
        } footer: {
            Text("Stored in the image's metadata.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var secretsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.buildDraft.secrets,
                keyPrompt: "id", valuePrompt: { _ in "File" },
                emptyText: "No secrets",
                selectedRow: $selectedRow, focus: $focus,
                chooseFile: { chooseSecretFile() }
            )
        } header: {
            Text("Secrets")
        } footer: {
            Text("A file's contents, read by RUN --mount=type=secret,id=<id> and never stored in the image.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var optionsSection: some View {
        @Bindable var model = model
        Section {
            Toggle(isOn: $model.buildDraft.pull) {
                Text("Pull newer base images")
                Text("Checks the registry for each FROM image instead of using the copy on this Mac.")
            }
            Toggle(isOn: $model.buildDraft.noCache) {
                Text("Don't use cached layers")
                Text("Runs every step again. Slower, but picks up changes the cache would hide.")
            }
            Toggle(isOn: $model.buildDraft.forwardSSHAgent) {
                Text("Forward the SSH agent")
                Text(hasSSHAgent
                     ? "For RUN --mount=type=ssh, e.g. to clone private repositories."
                     : "No SSH agent is running for Container.")
            }
            .disabled(!hasSSHAgent && !model.buildDraft.forwardSSHAgent)
            if let builder = model.systemSettings?.builder {
                LabeledContent("Builder") {
                    HStack(spacing: 8) {
                        Text("\(builder.cpus) CPUs, \(ByteCountFormatter.string(fromByteCount: Int64(builder.memoryBytes), countStyle: .memory))")
                            .foregroundStyle(.secondary)
                        Button("Change…") { openSettings() }
                            .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Options")
        }
    }

    // MARK: Data

    /// Named stages, plus a target typed before the Dockerfile changed.
    private var targetChoices: [String] {
        var names = summary?.stageNames ?? []
        let target = model.buildDraft.target
        if !target.isEmpty, !names.contains(target) { names.append(target) }
        return names
    }

    /// The Dockerfile's ARGs not yet in the list.
    private var unusedArguments: [DockerfileSummary.Argument] {
        let used = Set(model.buildDraft.buildArgs.map(\.key))
        return (summary?.arguments ?? []).filter { !used.contains($0.name) }
    }

    private func stagesText(_ summary: DockerfileSummary) -> String {
        let count = summary.stages.count
        let names = summary.stageNames
        let base = count == 1 ? "1 stage" : "\(count) stages"
        return names.isEmpty ? base : "\(base): \(names.joined(separator: ", "))"
    }

    private func readDockerfile() async {
        guard let url = model.buildDraft.dockerfileURL() else {
            summary = nil
            return
        }
        summary = await Task.detached(priority: .userInitiated) { () -> DockerfileSummary? in
            // Far past the builder's limit is not a Dockerfile worth reading.
            guard let data = try? Data(contentsOf: url), data.count < 1 << 20 else { return nil }
            return DockerfileSummary.parse(String(decoding: data, as: UTF8.self))
        }.value
    }

    // MARK: Actions

    private func build() {
        guard model.systemStatus == .running, case .success(let request) = model.buildDraft.request() else { return }
        Task { await model.buildImage(request) }
    }

    private func chooseContext() {
        let panel = NSOpenPanel()
        panel.title = "Choose the Build Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.buildDraft.contextPath = ImageBuildDraft.displayPath(url)
        if model.buildDraft.tag.isEmpty, let found = DockerfileName.defaultFile(in: url) {
            model.buildDraft.tag = ImageBuildDraft(dockerfile: found).tag
        }
    }

    private func chooseDockerfile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Dockerfile"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let context = model.buildDraft.contextURL() { panel.directoryURL = context }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let filled = ImageBuildDraft(dockerfile: url)
        if model.buildDraft.contextPath.isEmpty { model.buildDraft.contextPath = filled.contextPath }
        model.buildDraft.dockerfilePath = model.buildDraft.dockerfileFieldText(for: url)
        if model.buildDraft.tag.isEmpty { model.buildDraft.tag = filled.tag }
    }

    /// Picks the file for the selected secret row (or a new row named after the file).
    private func chooseSecretFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose the Secret's File"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = ImageBuildDraft.displayPath(url)
        if let index = model.buildDraft.secrets.firstIndex(where: { $0.id == selectedRow }) {
            model.buildDraft.secrets[index].value = path
            if model.buildDraft.secrets[index].key.isEmpty {
                model.buildDraft.secrets[index].key = Self.secretID(for: url)
            }
        } else {
            let entry = KeyValueEntry(key: Self.secretID(for: url), value: path)
            model.buildDraft.secrets.append(entry)
            selectedRow = entry.id
        }
    }

    /// `npmrc` for `~/.npmrc`, `api-token` for `api token.txt`.
    private static func secretID(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let id = name.lowercased().map { $0.isLetter || $0.isNumber || "_-.".contains($0) ? $0 : "-" }
        return String(id).isEmpty ? "secret" : String(id)
    }
}

// MARK: - List rows

/// Which text field of which list row has the keyboard focus.
private struct RowFocus: Hashable {
    enum Column: Hashable { case key, value }
    var row: UUID
    var column: Column
}

/// A list field as rows of a form section, like the DNS servers list in System
/// Settings: one row per entry, then a bar with + and − (removing the selected row) and,
/// when given, a menu of entries to add.
private struct KeyValueRows: View {
    struct Suggestion: Identifiable {
        var id: String { title }
        var title: String
        var entry: KeyValueEntry
    }

    @Binding var entries: [KeyValueEntry]
    let keyPrompt: String
    /// The value column's placeholder for a row's key; nil shows one column only.
    let valuePrompt: ((String) -> String)?
    let emptyText: String
    @Binding var selectedRow: UUID?
    var focus: FocusState<RowFocus?>.Binding
    var suggestions: [Suggestion] = []
    var suggestionsTitle = ""
    /// Shows a "Choose File…" button that fills the selected row's value.
    var chooseFile: (() -> Void)?

    private var selectedIndex: Int? {
        entries.firstIndex { $0.id == selectedRow }
    }

    var body: some View {
        if entries.isEmpty {
            Text(emptyText)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach($entries) { $entry in
            row($entry)
        }
        bar
    }

    private func row(_ entry: Binding<KeyValueEntry>) -> some View {
        let id = entry.wrappedValue.id
        return HStack(spacing: 10) {
            TextField("Name", text: entry.key, prompt: Text(keyPrompt))
                .focused(focus, equals: RowFocus(row: id, column: .key))
                .frame(maxWidth: valuePrompt == nil ? .infinity : 220, alignment: .leading)
            if let valuePrompt {
                Divider()
                TextField("Value", text: entry.value, prompt: Text(valuePrompt(entry.wrappedValue.key)))
                    .focused(focus, equals: RowFocus(row: id, column: .value))
                    .truncationMode(.head)
            }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .font(.body.monospaced())
        .contentShape(Rectangle())
        .onTapGesture { selectedRow = id }
        .listRowBackground(selectedRow == id ? Color.accentColor.opacity(0.14) : nil)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            Button {
                add(KeyValueEntry())
            } label: {
                Image(systemName: "plus").frame(width: 22, height: 18)
            }
            .help("Add a row")
            Divider().frame(height: 14)
            Button {
                remove()
            } label: {
                Image(systemName: "minus").frame(width: 22, height: 18)
            }
            .disabled(selectedIndex == nil)
            .help("Remove the selected row")
            if let chooseFile {
                Divider().frame(height: 14)
                Button("Choose File…", action: chooseFile)
                    .help("Use a file for the selected secret, or add one")
            }
            Spacer()
            if !suggestions.isEmpty {
                Menu(suggestionsTitle) {
                    ForEach(suggestions) { suggestion in
                        Button(suggestion.title) { add(suggestion.entry, focusValue: true) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .buttonStyle(.borderless)
    }

    private func add(_ entry: KeyValueEntry, focusValue: Bool = false) {
        var entry = entry
        entry.id = UUID()
        entries.append(entry)
        selectedRow = entry.id
        let column: RowFocus.Column = focusValue && valuePrompt != nil ? .value : .key
        // The field exists only after this update.
        DispatchQueue.main.async { focus.wrappedValue = RowFocus(row: entry.id, column: column) }
    }

    private func remove() {
        guard let index = selectedIndex else { return }
        entries.remove(at: index)
        guard !entries.isEmpty else {
            selectedRow = nil
            return
        }
        selectedRow = entries[min(index, entries.count - 1)].id
    }
}

// MARK: - Output

private struct BuildOutputView: View {
    @Environment(ContainersViewModel.self) private var model
    let build: ImageBuild
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            statusIcon
            VStack(alignment: .leading, spacing: 2) {
                Text("Build \(build.request.tag)")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }

        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                Text(build.output.text.isEmpty ? " " : build.output.text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Color.clear.frame(height: 1).id("end")
            }
            .frame(height: 300)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            .onChange(of: build.output) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }

        HStack {
            if build.isRunning {
                Button("Stop Build", role: .destructive) { model.cancelBuild() }
                Spacer()
                Button("Hide", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                    .help("The build keeps running; the Images page shows it")
            } else {
                Button("Edit and Build Again") { model.dismissFinishedBuild() }
                Spacer()
                Button("Done") {
                    dismiss()
                    model.dismissFinishedBuild()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch build.status {
        case .running:
            ProgressView().controlSize(.small)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        switch build.status {
        case .running: build.step + "…"
        case .succeeded(let reference): "Built \(ContainersViewModel.shortReference(reference))"
        case .failed(let message): message
        case .cancelled: "Stopped"
        }
    }

    private var statusColor: Color {
        if case .failed = build.status { return .red }
        return .secondary
    }
}

// MARK: - Banner

/// A build running with its sheet hidden: what it builds, its step, and a way back.
struct ImageBuildBanner: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if let build = model.imageBuild, build.isRunning, !model.isBuildSheetPresented {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Building \(build.request.tag)")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(build.step)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Show Output") { model.openBuildSheet() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)
            .padding(.top, 8)
        }
    }
}

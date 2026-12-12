import AppKit
import SwiftUI

/// Creates a container from an image and starts it, like `container run -d`. While the
/// image is fetched the footer shows progress; hiding the sheet leaves the run going.
struct RunContainerSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// The row the − buttons remove: the last one clicked or typed in.
    @State private var selectedRow: UUID?
    @FocusState private var focus: RowFocus?
    @State private var showsAdvanced = false

    private var hasSSHAgent: Bool {
        !(ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]?.isEmpty ?? true)
    }

    private var existingNames: Set<String> { Set(model.containers.map(\.id)) }

    var body: some View {
        let request = model.runDraft.request(existingNames: existingNames)

        VStack(spacing: 0) {
            header
            Divider()
            Form {
                imageSection
                processSection
                portsSection
                mountsSection
                environmentSection
                resourcesSection
                labelsSection
                optionsSection
                advancedSection
                commandLineSection(request: request)
            }
            .formStyle(.grouped)
            .disabled(model.containerLaunch != nil)
            Divider()
            footer(request: request)
        }
        .frame(width: 640, height: 720)
        .task {
            showsAdvanced = model.runDraft.hasAdvancedOptions
            await loadDefaults()
        }
        .onChange(of: focus) { _, focused in
            if let focused { selectedRow = focused.row }
        }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("Run Container").font(.headline)
                Text("Creates a container from an image and starts it, like container run -d. Images not on this Mac are pulled first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func footer(request: Result<ContainerRunRequest, ContainerRunDraftError>) -> some View {
        let launch = model.containerLaunch
        let canRun = (try? request.get()) != nil && model.systemStatus == .running && launch == nil
        return HStack(spacing: 10) {
            Group {
                if let launch {
                    LaunchProgressView(progress: launch.progress)
                } else if model.systemStatus != .running {
                    Label("Start the container system to run containers.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if let runError = model.runError {
                    Label(runError, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else if case .failure(let error) = request, !model.runDraft.image.isEmpty {
                    Label(error.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if launch != nil {
                Button("Hide") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("The container keeps starting and shows up in the list when it's running")
            } else {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Button(model.runDraft.startAfterCreate ? "Run" : "Create", action: run)
                .keyboardShortcut(.defaultAction)
                .disabled(!canRun)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Sections

    @ViewBuilder private var imageSection: some View {
        @Bindable var model = model
        Section {
            LabeledContent("Image") {
                HStack {
                    TextField("Image", text: $model.runDraft.image, prompt: Text("nginx:latest"))
                        .labelsHidden()
                        .onSubmit(run)
                        .imageReferenceSuggestions(text: $model.runDraft.image, local: localImages) { previous, chosen in
                            followImageWithName(from: previous, to: chosen)
                        }
                    if !localImages.isEmpty {
                        Menu {
                            ForEach(localImages, id: \.self) { reference in
                                Button(reference) { pickImage(reference) }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Choose an image on this Mac")
                    }
                }
            }
            TextField("Name", text: $model.runDraft.name, prompt: Text("Random when empty"))
                .onSubmit(run)
            Picker("Platform", selection: $model.runDraft.platform) {
                Text("From the image").tag("")
                Text("arm64 (this Mac)").tag(ContainerRunDraft.arm64)
                Text("amd64 (Intel, with Rosetta)").tag(ContainerRunDraft.amd64)
            }
        } header: {
            Text("Image")
        } footer: {
            Text("The name is also the container's id and its host name on the container network.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var processSection: some View {
        @Bindable var model = model
        Section {
            TextField("Command", text: $model.runDraft.command, prompt: Text("The image's default"))
            TextField("Entrypoint", text: $model.runDraft.entrypoint, prompt: Text("The image's default"))
            TextField("Working directory", text: $model.runDraft.workingDirectory, prompt: Text("The image's default"))
            TextField("User", text: $model.runDraft.user, prompt: Text("name or uid[:gid]"))
        } header: {
            Text("Process")
        } footer: {
            Text("The command is split into arguments as a shell would, quotes included.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var portsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.runDraft.ports,
                keyPrompt: "8080", valuePrompt: { _ in "80" },
                emptyText: "No published ports",
                selectedRow: $selectedRow, focus: $focus
            )
        } header: {
            Text("Ports")
        } footer: {
            Text("A port on this Mac, then the container's. Add /udp for UDP, or 127.0.0.1: before the Mac's port to keep it local.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var mountsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.runDraft.mounts,
                keyPrompt: "~/src or a volume", valuePrompt: { _ in "/data" },
                emptyText: "No mounts",
                selectedRow: $selectedRow, focus: $focus,
                suggestions: model.volumes.map { volume in
                    KeyValueRows.Suggestion(title: volume.name, entry: KeyValueEntry(key: volume.name))
                },
                suggestionsTitle: "Add Volume",
                chooseFile: { chooseFolder() },
                chooseFileTitle: "Choose Folder…",
                chooseFileHelp: "Mount a folder from this Mac at the selected row, or add one"
            )
        } header: {
            Text("Mounts")
        } footer: {
            Text("A folder on this Mac or a volume (created if it doesn't exist), then the path inside the container. Add :ro to the path to mount it read-only.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var environmentSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.runDraft.environment,
                keyPrompt: "NAME", valuePrompt: { _ in "value" },
                emptyText: "No environment variables",
                selectedRow: $selectedRow, focus: $focus
            )
        } header: {
            Text("Environment")
        }
    }

    @ViewBuilder private var resourcesSection: some View {
        @Bindable var model = model
        Section {
            Picker("Network", selection: $model.runDraft.network) {
                Text("Default").tag("")
                ForEach(model.networks.filter { !$0.isBuiltin }.map(\.name), id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            Toggle(isOn: $model.runDraft.customResources) {
                Text("Custom CPUs and memory")
                Text(defaultResourcesText)
            }
            if model.runDraft.customResources {
                ResourceSliderRow.cpus(value: model.runDraft.cpus) { model.runDraft.cpus = $0 }
                ResourceSliderRow.memory(bytes: model.runDraft.memoryBytes) { model.runDraft.memoryBytes = $0 }
            }
        } header: {
            Text("Network and resources")
        }
    }

    @ViewBuilder private var labelsSection: some View {
        @Bindable var model = model
        Section {
            KeyValueRows(
                entries: $model.runDraft.labels,
                keyPrompt: "com.example.team", valuePrompt: { _ in "value" },
                emptyText: "No labels",
                selectedRow: $selectedRow, focus: $focus
            )
        } header: {
            Text("Labels")
        }
    }

    @ViewBuilder private var optionsSection: some View {
        @Bindable var model = model
        Section {
            Toggle(isOn: $model.runDraft.removeWhenStopped) {
                Text("Delete when it stops")
                Text("Like --rm: the container and its logs go once its process exits.")
            }
            Toggle(isOn: $model.runDraft.useInit) {
                Text("Run an init process")
                Text("Forwards signals and reaps zombie processes, for commands that don't.")
            }
            Toggle(isOn: $model.runDraft.readOnly) {
                Text("Read-only root filesystem")
                Text("Only mounts can be written to.")
            }
            Toggle(isOn: $model.runDraft.rosetta) {
                Text("Enable Rosetta")
                Text("Runs amd64 Linux binaries inside an arm64 container. amd64 images get it anyway.")
            }
            Toggle(isOn: $model.runDraft.forwardSSHAgent) {
                Text("Forward the SSH agent")
                Text(hasSSHAgent
                     ? "Lets the container use this Mac's SSH keys, e.g. for git."
                     : "No SSH agent is running for Container.")
            }
            .disabled(!hasSSHAgent && !model.runDraft.forwardSSHAgent)
            Toggle(isOn: $model.runDraft.virtualization) {
                Text("Nested virtualization")
                Text("Exposes virtualization to the container. Needs an M3 or later Mac and a kernel that supports it.")
            }
        } header: {
            Text("Options")
        }
    }

    @ViewBuilder private var advancedSection: some View {
        @Bindable var model = model
        Section {
            DisclosureGroup("Advanced options", isExpanded: $showsAdvanced) {
                Toggle(isOn: $model.runDraft.startAfterCreate) {
                    Text("Start it now")
                    Text("Off creates the container without starting it, like container create.")
                }
                LabeledContent("Environment files") {
                    HStack {
                        TextField("Environment files", text: $model.runDraft.envFiles, prompt: Text("~/app/.env"))
                            .labelsHidden()
                        Button("Choose…", action: chooseEnvFile)
                    }
                }
                TextField("Network aliases", text: $model.runDraft.networkAliases, prompt: Text("db cache"))
                TextField("tmpfs mounts", text: $model.runDraft.tmpfs, prompt: Text("/tmp /run:size=64m"))
                TextField("/dev/shm size", text: $model.runDraft.shmSize, prompt: Text("64M"))
                Toggle("Don't configure DNS", isOn: $model.runDraft.noDNS)
                Group {
                    TextField("DNS servers", text: $model.runDraft.dnsServers, prompt: Text("1.1.1.1"))
                    TextField("DNS search domains", text: $model.runDraft.dnsSearchDomains, prompt: Text("example.test"))
                    TextField("DNS options", text: $model.runDraft.dnsOptions, prompt: Text("ndots:2"))
                    TextField("DNS domain", text: $model.runDraft.dnsDomain, prompt: Text("The system's default"))
                }
                .disabled(model.runDraft.noDNS)
                TextField("Add capabilities", text: $model.runDraft.capAdd, prompt: Text("CAP_NET_ADMIN"))
                TextField("Drop capabilities", text: $model.runDraft.capDrop, prompt: Text("CAP_NET_RAW or ALL"))
                TextField("Resource limits", text: $model.runDraft.ulimits, prompt: Text("nofile=1024:4096"))
                TextField("Kernel arguments", text: $model.runDraft.kernelArgs, prompt: Text("Added to the boot command line"))
            }
        } footer: {
            if showsAdvanced {
                Text("Separate several values with spaces. Aliases apply on the chosen network (or the default one); tmpfs mounts take options after a colon, e.g. /cache:size=128m.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func commandLineSection(request: Result<ContainerRunRequest, ContainerRunDraftError>) -> some View {
        if case .success(let request) = request {
            Section {
                HStack(alignment: .top) {
                    Text(request.commandLine)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(request.commandLine, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy the command")
                }
            } header: {
                Text("Command line")
            }
        }
    }

    // MARK: Data

    /// Images on this Mac, as the Images page names them.
    private var localImages: [String] {
        Array(Set(model.images.map { ContainersViewModel.shortReference($0.reference) })).sorted()
    }

    private var defaultResourcesText: String {
        guard let defaults = model.systemSettings?.containers else { return "Uses the system's defaults." }
        let memory = ByteCountFormatter.string(fromByteCount: Int64(defaults.memoryBytes), countStyle: .memory)
        return "Otherwise \(defaults.cpus) CPUs and \(memory), the system's defaults."
    }

    /// Starts the resource sliders at the system's defaults.
    private func loadDefaults() async {
        if model.systemSettings == nil { await model.loadSystemSettings() }
        guard !model.runDraft.customResources, let defaults = model.systemSettings?.containers else { return }
        model.runDraft.cpus = min(max(defaults.cpus, 1), ContainerSystemSettings.hostCPUCount)
        model.runDraft.memoryBytes = min(
            max(defaults.memoryBytes, ContainerSystemSettings.minimumMemoryBytes),
            ContainerSystemSettings.maximumMemoryBytes
        )
    }

    // MARK: Actions

    private func run() {
        guard model.systemStatus == .running, model.containerLaunch == nil,
              case .success(let request) = model.runDraft.request(existingNames: existingNames)
        else { return }
        Task { await model.runContainer(request) }
    }

    private func pickImage(_ reference: String) {
        let previous = model.runDraft.image
        model.runDraft.image = reference
        followImageWithName(from: previous, to: reference)
    }

    /// Names the container after a chosen image, unless the user typed a name of their own.
    private func followImageWithName(from previous: String, to reference: String) {
        let previousSuggestion = ContainerRunDraft.suggestedName(for: previous)
        if model.runDraft.name.isEmpty || model.runDraft.name == previousSuggestion {
            let suggested = ContainerRunDraft.suggestedName(for: reference)
            model.runDraft.name = existingNames.contains(suggested) ? "" : suggested
        }
    }

    /// Adds an environment file to the list, quoted when its path needs it.
    private func chooseEnvFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose an Environment File"
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        // Files like .env are hidden in Finder.
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK else { return }
        let words = panel.urls.map { ShellWords.quoted(ImageBuildDraft.displayPath($0)) }
        let current = model.runDraft.envFiles.trimmingCharacters(in: .whitespaces)
        model.runDraft.envFiles = ([current].filter { !$0.isEmpty } + words).joined(separator: " ")
    }

    /// Picks a folder for the selected mount row (or a new row mounting it at
    /// `/<folder name>`).
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Folder to Mount"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = ImageBuildDraft.displayPath(url)
        if let index = model.runDraft.mounts.firstIndex(where: { $0.id == selectedRow }) {
            model.runDraft.mounts[index].key = path
            if model.runDraft.mounts[index].value.isEmpty {
                model.runDraft.mounts[index].value = "/" + url.lastPathComponent
            }
        } else {
            let entry = KeyValueEntry(key: path, value: "/" + url.lastPathComponent)
            model.runDraft.mounts.append(entry)
            selectedRow = entry.id
        }
    }
}

/// The run's current step with a bar, in the sheet's footer.
private struct LaunchProgressView: View {
    let progress: ImageTransferProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([progress.step, progress.detail].compactMap(\.self).joined(separator: " · "))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .frame(maxWidth: 320)
    }
}

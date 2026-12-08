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
        VStack(alignment: .leading, spacing: 14) {
            if let build = model.imageBuild {
                BuildOutputView(build: build, dismiss: { dismiss() })
            } else {
                BuildImageForm(dismiss: { dismiss() })
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

// MARK: - Form

private struct BuildImageForm: View {
    @Environment(ContainersViewModel.self) private var model
    let dismiss: () -> Void

    var body: some View {
        @Bindable var model = model
        let request = model.buildDraft.request()
        let canBuild = (try? request.get()) != nil && model.systemStatus == .running

        Text("Build Image")
            .font(.headline)

        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("Build folder:").gridColumnAlignment(.trailing)
                HStack {
                    TextField("Build folder", text: $model.buildDraft.contextPath,
                              prompt: Text("The folder COPY and ADD read from"))
                        .labelsHidden()
                    Button("Choose…") { chooseContext() }
                }
            }
            GridRow {
                Text("Dockerfile:")
                HStack {
                    TextField("Dockerfile", text: $model.buildDraft.dockerfilePath,
                              prompt: Text("Dockerfile in the build folder"))
                        .labelsHidden()
                    Button("Choose…") { chooseDockerfile() }
                }
            }
            GridRow {
                Text("Name:")
                TextField("Name", text: $model.buildDraft.tag, prompt: Text("e.g. myapp:latest"))
                    .labelsHidden()
                    .onSubmit(build)
            }
            GridRow {
                Text("Platform:")
                Picker("Platform", selection: $model.buildDraft.platform) {
                    ForEach(ImageBuildDraft.Platform.allCases) { platform in
                        Text(platform.title).tag(platform)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            GridRow {
                Text("Target stage:")
                TextField("Target stage", text: $model.buildDraft.target, prompt: Text("The last stage"))
                    .labelsHidden()
            }
            GridRow(alignment: .top) {
                Text("Build arguments:")
                TextField("Build arguments", text: $model.buildDraft.buildArgs,
                          prompt: Text("KEY=value, one per line"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...5)
                    .font(.body.monospaced())
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Toggle("Don't use cached layers", isOn: $model.buildDraft.noCache)
            }
        }
        .textFieldStyle(.roundedBorder)

        if model.systemStatus != .running {
            Text("Start the container system to build.")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if case .failure(let error) = request, !model.buildDraft.contextPath.isEmpty {
            Text(error.message)
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            Text("Builds in Container's BuildKit builder, which starts on first use.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: dismiss)
                .keyboardShortcut(.cancelAction)
            Button("Build", action: build)
                .keyboardShortcut(.defaultAction)
                .disabled(!canBuild)
        }
    }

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
        model.buildDraft.contextPath = url.path(percentEncoded: false)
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
        if !model.buildDraft.contextPath.isEmpty {
            panel.directoryURL = URL(filePath: model.buildDraft.contextPath, directoryHint: .isDirectory)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let filled = ImageBuildDraft(dockerfile: url)
        model.buildDraft.dockerfilePath = filled.dockerfilePath
        if model.buildDraft.contextPath.isEmpty { model.buildDraft.contextPath = filled.contextPath }
        if model.buildDraft.tag.isEmpty { model.buildDraft.tag = filled.tag }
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

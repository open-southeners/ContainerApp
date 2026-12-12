import Observation
import Foundation

// MARK: - Sidebar and detail tab enums

enum SidebarSection: String, CaseIterable, Hashable {
    case all
    case running
    case stopped
    case images
    case volumes
    case networks
    case compose
    case system

    var displayName: String {
        switch self {
        case .all:      return "All Containers"
        case .running:  return "Running"
        case .stopped:  return "Stopped"
        case .images:   return "Images"
        case .volumes:  return "Volumes"
        case .networks: return "Networks"
        case .compose:  return "Compose"
        case .system:   return "System"
        }
    }

    var systemImage: String {
        switch self {
        case .all:      return "shippingbox"
        case .running:  return "play.circle"
        case .stopped:  return "stop.circle"
        case .images:   return "square.3.layers.3d"
        case .volumes:  return "cylinder"
        case .networks: return "point.3.connected.trianglepath.dotted"
        case .compose:  return "doc.text"
        case .system:   return "gearshape.2"
        }
    }
}

/// The sidebar's headed groups, in order.
enum SidebarGroup: String, CaseIterable, Hashable {
    case containers
    case resources
    case projects
    case runtime

    var title: String {
        switch self {
        case .containers: "Containers"
        case .resources: "Resources"
        case .projects: "Projects"
        case .runtime: "Runtime"
        }
    }

    var sections: [SidebarSection] {
        switch self {
        case .containers: [.all, .running, .stopped]
        case .resources: [.images, .volumes, .networks]
        case .projects: [.compose]
        case .runtime: [.system]
        }
    }
}

/// The views of the container detail panel, shown as buttons in its header.
enum ContainerDetailTab: String, CaseIterable, Hashable {
    case overview
    case environment
    case logs
    case stats

    var displayName: String {
        switch self {
        case .overview:    return "Overview"
        case .environment: return "Environment"
        case .logs:        return "Logs"
        case .stats:       return "Stats"
        }
    }

    var systemImage: String {
        switch self {
        case .overview:    return "info.circle"
        case .environment: return "list.bullet.rectangle"
        case .logs:        return "doc.text"
        case .stats:       return "chart.xyaxis.line"
        }
    }
}

// MARK: - View model

@MainActor
@Observable
final class ContainersViewModel {
    var containers: [ContainerSummary] = []
    var stats: [ContainerStats] = []
    var selectedContainerID: String? {
        didSet {
            // Clear stale per-container text whenever the selection changes so the
            // detail panel never shows logs or details from the previously-selected
            // container (same pattern as `selectedImageID`).
            if selectedContainerID != oldValue {
                resetLogs()
                inspection = nil
            }
        }
    }
    var sidebarSelection: SidebarSection? = .all
    /// Column sort chosen by clicking the containers table headers. Empty keeps the
    /// runtime's order.
    var containerSortOrder: [KeyPathComparator<ContainerSummary>] = []
    /// Column sort of the images table. Empty keeps the runtime's order.
    var imageSortOrder: [KeyPathComparator<ImageSummary>] = []
    /// Column sort of the compose projects table. Empty keeps the order projects were added.
    var composeSortOrder: [KeyPathComparator<ComposeProjectRow>] = []
    var detailTab: ContainerDetailTab = .overview
    /// The selected container's log as followed so far, newest last, capped at
    /// `logLineLimit` lines.
    private(set) var logLines: [String] = []
    /// A last line still being written, shown after `logLines` until it completes.
    private(set) var logPartialLine: String?
    /// Which log the Logs tab follows.
    var logSource: LogSource = .output {
        didSet { if logSource != oldValue { resetLogs() } }
    }
    /// While paused the Logs tab stops reading; resuming catches up from where it stopped.
    var isLogPaused = false
    /// Where the next log read starts; nil reads the tail afresh.
    private var logOffset: UInt64?
    @ObservationIgnored private let widgetBridge = WidgetBridge()
    /// A read of the log has finished (or failed) since it was last reset.
    private(set) var hasReadLog = false
    /// Bumped whenever the shown log starts over, so the view replaces its text.
    private(set) var logGeneration = 0
    /// How many lines the Logs tab keeps; older ones are dropped.
    static let logLineLimit = 5_000
    /// `inspect` result for the selected container: the Overview tab's details and
    /// the JSON Copy JSON copies. `nil` until loaded.
    var inspection: ContainerInspection?
    var systemStatus: ContainerSystemStatus = .unknown("Not checked")
    var isLoading: Bool = false
    var errorMessage: String?
    /// The container system's `config.toml` settings, read on demand by the Settings page;
    /// nil until loaded or while the system isn't running.
    var systemSettings: ContainerSystemSettings?
    /// Why `systemSettings` couldn't be read, other than the system not running.
    var systemSettingsError: String?
    /// Why the last settings change couldn't be saved; cleared by the next one.
    var systemSettingsSaveError: String?
    /// Counts settings reloads, so editing controls can reset to the saved values.
    private(set) var systemSettingsRevision = 0

    // MARK: Image state

    /// All locally-available images, refreshed alongside containers.
    var images: [ImageSummary] = []
    /// The id of the currently-selected image row, driving the detail panel.
    var selectedImageID: String? {
        didSet {
            // Clear stale inspect data whenever the selection changes so the
            // detail panel never shows the previously-selected image's details.
            if selectedImageID != oldValue {
                imageInspection = nil
            }
        }
    }
    /// `container image inspect` for the selected image: its JSON and details.
    var imageInspection: ImageInspection?
    /// Transient result of the most recent prune, e.g. `"Deleted 2 containers and
    /// freed 4.6 GB"`.  Cleared when the user dismisses.
    var pruneSummary: String?
    /// Why some dropped or opened items weren't added as Compose projects; shown
    /// briefly over the dashboard. Nil when there's nothing to say.
    var fileDropNotice: String?
    /// Bumped by each `openComposeFiles(_:)`, so a slow one finishing after a newer
    /// one is ignored.
    private var fileDropGeneration = 0
    /// The pull, push or load running now, with its progress; nil when none is.
    var imageTransfer: ImageTransfer?
    /// Whether the Build Image sheet is showing.
    var isBuildSheetPresented = false
    /// The Build Image sheet's fields; kept between openings, filled in by drops.
    var buildDraft = ImageBuildDraft()
    /// The running build, or the last one until the sheet goes back to its form.
    var imageBuild: ImageBuild?
    /// The running build's task, for `cancelBuild()`.
    private var buildTask: Task<Result<String, any Error>, Never>?
    /// Result of the last pull, tag, push, save, load or build, e.g. "Pulled nginx:latest".
    var imageActionResult: String?

    // MARK: Run container state

    /// Whether the Run Container sheet is showing.
    var isRunSheetPresented = false
    /// The Run Container sheet's fields; kept until a run succeeds.
    var runDraft = ContainerRunDraft()
    /// The run in progress, with its image fetch progress; nil when none is.
    var containerLaunch: ContainerLaunch?
    /// Why the last run failed, shown in the sheet.
    var runError: String?

    // MARK: Builder state

    /// The BuildKit builder container; nil when there's none or it isn't loaded yet.
    var builderStatus: BuilderStatus?
    /// Whether `builderStatus` has been read since the system started, so nil means
    /// "no builder" rather than "not loaded".
    var builderStatusLoaded = false
    /// What's being done to the builder now: "Starting", "Stopping" or "Deleting".
    var builderAction: String?
    /// Why the last builder action failed.
    var builderError: String?

    // MARK: Disk usage and DNS (Settings)

    /// `container system df`; nil until loaded or while the system is stopped.
    var diskUsage: DiskUsageSummary?
    /// Why `diskUsage` couldn't be read, other than the system not running.
    var diskUsageError: String?
    /// The local DNS domains set up on this Mac.
    var dnsDomains: [String] = []
    /// Why the last DNS domain change failed.
    var dnsError: String?
    /// True while a DNS domain is being created or deleted (macOS may be asking for
    /// the administrator password).
    var isChangingDNS = false
    // MARK: Image updates

    /// The registry's last answer per image reference. An answer only applies to the
    /// image it was made against (`ImageUpdates.outcome(for:in:)`).
    var imageUpdateChecks: [String: ImageUpdateCheck] = [:]
    /// True while images are being checked with their registries.
    var isCheckingImageUpdates = false
    /// When images were last checked, in the background or on request.
    var lastImageUpdateCheck: Date?
    /// Set at launch (not while hosting tests): `refresh` then checks images with
    /// their registries every `ImageUpdates.checkInterval`, unless turned off in Settings.
    @ObservationIgnored var checksImageUpdatesInBackground = false
    /// UserDefaults key of the Settings toggle; unset means on.
    static let imageUpdateChecksKey = "checkImageUpdates"
    /// The container being recreated, with its step and pull progress.
    var containerRecreation: ContainerRecreation?
    /// The container whose Recreate sheet is showing.
    var containerToRecreate: ContainerSummary?

    /// The registries this Mac is signed in to (`container registry list`).
    var registryLogins: [RegistryLogin] = []
    /// Why the registry logins couldn't be listed, or the last sign-out failed.
    var registryError: String?

    // MARK: Pinned containers

    /// Pinned container ids, in the order they were pinned (`PinnedContainers`).
    var pinnedContainerIDs: [String] = []
    @ObservationIgnored var pinnedWatcher = PinnedChangeWatcher()

    // MARK: Rebuild

    /// How each image built in the app was built, by reference (`ImageBuildRecipes`).
    var buildRecipes: [String: ImageBuildRequest] = [:]

    // MARK: System page

    var systemInfo: ContainerSystemInfo?
    var systemInfoError: String?
    var systemLogEntries: [SystemLogEntry] = []
    var systemLogWindow: SystemLogWindow = .fiveMinutes
    var systemLogError: String?
    var isLoadingSystemLogs = false

    // MARK: Sheets and confirmations
    // Kept here rather than in the views so the menu bar can open them too.

    /// The prune whose confirmation sheet is showing.
    var pruneRequest: PruneKind?
    var isPullSheetPresented = false
    var isNewVolumeSheetPresented = false
    var isNewNetworkSheetPresented = false
    /// The image the Tag sheet is naming.
    var imageToTag: ImageSummary?
    /// The image, volume, network or Compose project waiting for its delete confirmation.
    var imageToDelete: ImageSummary?
    var volumeToDelete: VolumeSummary?
    var networkToDelete: NetworkSummary?
    var projectToRemove: ComposeProject?

    // MARK: Command palette and Spotlight

    var isCommandPalettePresented = false
    /// Puts containers in Spotlight after each refresh; set at launch, never in tests
    /// or demo mode.
    @ObservationIgnored var indexesContainersInSpotlight = false
    /// What Spotlight was last given, so an unchanged list isn't indexed again.
    @ObservationIgnored var spotlightIndexed: [ContainerEntity]?

    // MARK: Volume state

    /// All volumes, refreshed alongside containers.
    var volumes: [VolumeSummary] = []
    /// The name of the selected volume row, driving the detail panel.
    var selectedVolumeName: String?
    /// Column sort of the volumes table. Empty keeps the runtime's order.
    var volumeSortOrder: [KeyPathComparator<VolumeSummary>] = []
    var volumeSearchText = ""

    // MARK: Network state

    /// All networks, refreshed alongside containers.
    var networks: [NetworkSummary] = []
    /// The name of the selected network row, driving the detail panel.
    var selectedNetworkName: String?
    /// Column sort of the networks table. Empty keeps the runtime's order.
    var networkSortOrder: [KeyPathComparator<NetworkSummary>] = []
    var networkSearchText = ""

    // MARK: Compose state

    /// All registered compose projects, reparsed from disk on each refresh.
    var composeProjects: [ComposeProject] = []

    /// The id (absolute compose-file path) of the currently-selected project row.
    var selectedComposeProjectID: String? {
        didSet {
            // Clear stale action output whenever the selection changes so the
            // detail panel never shows output from a previously-selected project.
            if selectedComposeProjectID != oldValue {
                lastComposeOutput = nil
            }
        }
    }

    /// `nil` = not yet probed; `true` = binary found; `false` = binary absent → install prompt.
    var composeAvailable: Bool?

    /// Version string returned by `container-compose --version`, e.g.
    /// `"container-compose version 0.12.0"`. Set alongside `composeAvailable`.
    var composeVersion: String?

    /// Versions shown in the About window, loaded by `loadAboutVersions()`.
    var componentVersions: ContainerComponentVersions?
    /// `container-compose`'s version number, read for the About window; nil when it
    /// isn't installed.
    var aboutComposeVersion: String?

    /// Project ids with an in-flight up/down/build action.
    var busyComposeProjects: Set<String> = []

    /// Trimmed stdout of the last finished compose action, displayed in the detail panel.
    var lastComposeOutput: String?

    let runtime: any ContainerRuntime
    private let composeRuntime: any ComposeRuntime
    let composeStore: ComposeProjectStore

    /// Previous CPU sample per container id: (cumulative usec, wall-clock instant).
    private var cpuSamples: [String: (usec: Int64, time: Date)] = [:]

    // MARK: Live stats

    /// Recent samples per running container, recorded by the live poll; drives the
    /// Stats view's graphs.
    var statsHistory: [String: ContainerStatsHistory] = [:]
    /// CPU and memory across all running containers; drives the menu bar.
    var systemStatsHistory = SystemStatsHistory()
    /// Seconds between live polls while a window or the popover is on screen, and the
    /// time one graph column stands for. With only the menu bar readout showing, polls
    /// come at `LivePollPace.background` and each fills several columns.
    static let livePollInterval: Duration = LivePollPace.showing.interval
    @ObservationIgnored private var livePollTask: Task<Void, Never>?
    /// Whether a window or the popover is on screen. The app sets it (`SurfaceWatcher`),
    /// which keeps AppKit out of the view model; until then every poll is at full pace.
    @ObservationIgnored var isShowingSurface: @MainActor () -> Bool = { true }
    /// The wait before the next live poll, and the pace it was started at.
    @ObservationIgnored private var livePollWait: (task: Task<Void, Never>, pace: LivePollPace)?
    /// When the histories last took a sample; nil while the system isn't running.
    @ObservationIgnored private var lastHistoryRecord: Date?

    // MARK: Unexpected stops

    /// Compares each live poll with the last to find containers that stopped without
    /// the app asking.
    @ObservationIgnored private var stopWatcher = ContainerStopWatcher()
    /// Posts the notices; nil (as in tests) posts nothing.
    @ObservationIgnored var stopNotifier: (any StopNotifying)?
    /// The last notice being prepared (log lines read, then posted); tests await it.
    @ObservationIgnored private(set) var stopNoticeTask: Task<Void, Never>?

    // MARK: Finished-task notices

    /// Posts the results of long tasks as notifications while the app is in the
    /// background; nil (as in tests) always uses the banners.
    @ObservationIgnored var completionNotifier: (any CompletionNotifying)?

    /// Shows a finished task's result: as a notification when Container is in the
    /// background and may post one, else in `banner`. A posted result clears the
    /// banner, so an older one doesn't linger on the page.
    private func report(
        _ notice: CompletionNotice,
        in banner: ReferenceWritableKeyPath<ContainersViewModel, String?>
    ) async {
        if let notifier = completionNotifier, await notifier.deliver(notice) {
            self[keyPath: banner] = nil
        } else {
            self[keyPath: banner] = notice.body
        }
    }

    init(
        runtime: some ContainerRuntime,
        composeRuntime: some ComposeRuntime = ContainerComposeCLIRuntime(),
        composeStore: ComposeProjectStore = ComposeProjectStore()
    ) {
        self.runtime = runtime
        self.composeRuntime = composeRuntime
        self.composeStore = composeStore
        pinnedContainerIDs = PinnedContainers.load(from: composeStore.defaults)
        buildRecipes = ImageBuildRecipes.load(from: composeStore.defaults)
    }

    // MARK: Computed properties

    var runningContainers: [ContainerSummary] {
        containers.filter { $0.state == .running }
    }

    var selectedContainer: ContainerSummary? {
        guard let selectedContainerID else { return nil }
        return containers.first { $0.id == selectedContainerID }
    }

    /// An image `showImage(_:)` asked the Images table to scroll to; the table
    /// clears it once it has.
    var imageToReveal: String?

    /// The local image with exactly this reference, e.g. the one a container runs.
    func image(withReference reference: String) -> ImageSummary? {
        images.first { $0.reference == reference }
    }

    /// Switches the dashboard to Images with `image` selected and scrolled into view.
    func showImage(_ image: ImageSummary) {
        sidebarSelection = .images
        selectedImageID = image.id
        imageToReveal = image.id
    }

    var selectedImage: ImageSummary? {
        guard let selectedImageID else { return nil }
        return images.first { $0.id == selectedImageID }
    }

    var selectedComposeProject: ComposeProject? {
        guard let selectedComposeProjectID else { return nil }
        return composeProjects.first { $0.id == selectedComposeProjectID }
    }

    /// What's typed in the toolbar search field, one per kind of list, so a search
    /// on one page doesn't hide rows on another. All, Running and Stopped share one.
    var containerSearchText = ""
    var imageSearchText = ""
    var composeSearchText = ""
    /// Bumped by Edit → Find (⌘F); the dashboard focuses its search field on each change.
    private(set) var searchFocusRequest = 0

    func requestSearchFocus() {
        searchFocusRequest += 1
    }

    /// Whether any of `fields` contains `query`, ignoring case and accents. An empty
    /// query matches everything.
    nonisolated static func matchesSearch(_ query: String, _ fields: String?...) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return fields.contains { $0?.localizedStandardContains(query) == true }
    }

    var filteredContainers: [ContainerSummary] {
        let filtered: [ContainerSummary]
        switch sidebarSelection {
        case .all, .none:
            filtered = containers
        case .running:
            filtered = containers.filter { $0.state == .running }
        case .stopped:
            filtered = containers.filter { $0.state != .running }
        case .images, .volumes, .networks, .compose, .system:
            return []
        }
        let searched = filtered.filter { Self.matchesSearch(containerSearchText, $0.name, $0.image) }
        return containerSortOrder.isEmpty ? searched : searched.sorted(using: containerSortOrder)
    }

    // MARK: Methods

    /// Refreshes containers, system status, stats, images, and compose projects.
    /// - Parameter quiet: when `true`, skips the `isLoading` toggle (suitable for
    ///   background polling so the UI doesn't flicker on every cycle).
    func refresh(quiet: Bool = false) async {
        if !quiet { isLoading = true }
        defer { if !quiet { isLoading = false } }

        do {
            // Fetch containers and system status together; a failure here is fatal
            // for the current cycle and routes through the central error handler.
            async let fetchedContainers = runtime.listContainers()
            async let fetchedStatus = runtime.systemStatus()
            // Stats arrive after the list (they sample every container), so running
            // containers keep their last numbers until then instead of going blank.
            containers = Self.carryingStats(into: try await fetchedContainers, from: containers)
            systemStatus = try await fetchedStatus
            errorMessage = nil
            updateSpotlightIndex()
        } catch {
            handle(error)
            return
        }

        // Fetch stats, images, and compose projects concurrently; failures in any
        // are non-fatal so a broken endpoint never blanks the container list.
        // Each branch is wrapped in a non-throwing async closure so that a throw from
        // one does not cancel the other's in-flight work.
        async let statsResult = fetchStats()
        async let imagesResult = fetchImages()
        async let volumesResult = fetchVolumes()
        async let networksResult = fetchNetworks()
        async let composeResult = fetchComposeProjects()

        switch await statsResult {
        case .success(let freshStats):
            mergeStats(freshStats)
        case .failure(let error):
            // Non-fatal: keep stale stats, surface a non-blocking error message.
            errorMessage = error.localizedDescription
        }

        switch await imagesResult {
        case .success(let freshImages):
            images = Self.markInUse(freshImages, containers: containers)
            checkImageUpdatesIfDue()
        case .failure(let error):
            // Non-fatal: keep stale image list, surface a non-blocking error message.
            errorMessage = error.localizedDescription
        }

        switch await volumesResult {
        case .success(let freshVolumes):
            volumes = freshVolumes
        case .failure(let error):
            errorMessage = error.localizedDescription
        }

        switch await networksResult {
        case .success(let freshNetworks):
            networks = freshNetworks
        case .failure(let error):
            errorMessage = error.localizedDescription
        }

        switch await composeResult {
        case .success(let (projects, version)):
            composeProjects = projects
            // version is non-nil only on the first probe (composeAvailable == nil).
            if let version {
                composeAvailable = true
                composeVersion = version
            }
        case .failure:
            // Non-fatal: keep stale compose project list.
            break
        }
    }

    /// Non-throwing wrapper for `runtime.stats` used by `refresh` to allow concurrent
    /// `async let` binding without propagating an error that would cancel sibling tasks.
    private func fetchStats() async -> Result<[ContainerStats], any Error> {
        do { return .success(try await runtime.stats(id: nil)) }
        catch { return .failure(error) }
    }

    /// Non-throwing wrapper for `runtime.listImages` used by `refresh` to allow
    /// concurrent `async let` binding without propagating an error that would cancel
    /// sibling tasks.
    private func fetchImages() async -> Result<[ImageSummary], any Error> {
        do { return .success(try await runtime.listImages()) }
        catch { return .failure(error) }
    }

    private func fetchVolumes() async -> Result<[VolumeSummary], any Error> {
        do { return .success(try await runtime.listVolumes()) }
        catch { return .failure(error) }
    }

    private func fetchNetworks() async -> Result<[NetworkSummary], any Error> {
        do { return .success(try await runtime.listNetworks()) }
        catch { return .failure(error) }
    }

    /// Reloads compose-file paths from the store and reparses each file off the main
    /// actor (disk I/O).  Also probes `composeRuntime.version()` the first time only.
    ///
    /// Returns the reparsed project list and — when a version probe was performed —
    /// the version string.  The version is `nil` when no probe was needed (subsequent
    /// calls after `composeAvailable` is already set).
    ///
    /// Parse failures for individual files produce a stub row with `isMissing = true`
    /// instead of aborting the entire list (same resilience policy as the image list).
    private func fetchComposeProjects() async -> Result<([ComposeProject], String?), any Error> {
        let paths = composeStore.paths()

        // Reparse each file off the main actor to avoid blocking the UI during disk I/O.
        let parsed: [ComposeProject] = await Task.detached(priority: .utility) {
            paths.map { path -> ComposeProject in
                let fileURL = URL(fileURLWithPath: path)
                do {
                    return try ComposeFileParser.load(fileURL: fileURL)
                } catch {
                    // Parse failure: return a stub with isMissing so the row is still
                    // visible with a warning indicator.
                    let folderURL = fileURL.deletingLastPathComponent()
                    let projectName = ComposeFileParser.projectName(name: nil, folderURL: folderURL)
                    var stub = ComposeProject(
                        id: path,
                        fileURL: fileURL,
                        projectName: projectName,
                        displayName: folderURL.lastPathComponent,
                        serviceNames: [],
                        serviceImages: [:]
                    )
                    stub.isMissing = true
                    return stub
                }
            }
        }.value
        let projects = withActiveProfiles(parsed)

        // Probe the compose binary version only when not yet determined.
        var versionString: String?
        if composeAvailable == nil {
            versionString = await composeRuntime.version()
            if versionString == nil {
                // Binary was not found — mark as unavailable immediately.
                composeAvailable = false
            }
        }

        return .success((projects, versionString))
    }

    /// Reads every component's version for the About window. Never fails: a part
    /// that can't be read shows as unavailable.
    func loadAboutVersions() async {
        async let versions = runtime.componentVersions()
        async let compose = composeRuntime.version()
        aboutComposeVersion = await compose.flatMap(VersionParsing.version(fromVersionOutput:))
        componentVersions = await versions
    }

    /// Starts polling the container list and stats every `livePollInterval` for the
    /// lifetime of the app, so the menu bar and graphs stay current with no window
    /// open. Calling it again does nothing.
    func startLivePolling() {
        guard livePollTask == nil else { return }
        widgetBridge.start { [weak self] requests in
            await self?.perform(requests)
        }
        livePollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollLive()
                await self.waitForNextLivePoll()
            }
        }
    }

    /// Waits out the current pace's interval; `surfacesChanged()` cuts a background
    /// wait short when something comes on screen.
    private func waitForNextLivePoll() async {
        let pace = LivePollPace(isShowing: isShowingSurface())
        let wait = Task {
            _ = try? await Task.sleep(for: pace.interval, tolerance: pace.tolerance)
        }
        livePollWait = (wait, pace)
        await withTaskCancellationHandler {
            await wait.value
        } onCancel: {
            wait.cancel()
        }
        livePollWait = nil
    }

    /// A window or the popover was shown, hidden, covered or uncovered. Something
    /// coming on screen during a background wait polls at once, so it never opens on
    /// numbers up to ten seconds old.
    func surfacesChanged() {
        guard let livePollWait, livePollWait.pace == .background, isShowingSurface() else { return }
        livePollWait.task.cancel()
    }

    /// One live poll: system status, then (when running) the container list and
    /// stats together, applied in one step and recorded into the history. Lighter
    /// than `refresh`: no images or compose projects, and errors stay quiet.
    func pollLive() async {
        let status = (try? await runtime.systemStatus()) ?? .unknown("Status unavailable")
        if status != systemStatus { systemStatus = status }
        guard status == .running else {
            noticeUnexpectedStop(stopWatcher.observe(system: status, containers: nil))
            _ = pinnedWatcher.observe(systemRunning: false, containers: nil, pinned: [])
            if !statsHistory.isEmpty { statsHistory = [:] }
            systemStatsHistory.reset()
            lastHistoryRecord = nil
            publishWidgetSnapshot()
            return
        }

        guard let fresh = try? await runtime.listContainersWithStats() else { return }
        let freshContainers = fresh.containers
        let freshStats = fresh.stats

        // A container the stats skipped (it was stopping) keeps its last numbers.
        containers = Self.carryingStats(into: freshContainers, from: containers)
        // Compose commands may stop or recreate their project's containers.
        for project in composeProjects where busyComposeProjects.contains(project.id) {
            expectChange(of: Self.serviceStatuses(for: project, containers: []).map(\.id))
        }
        noticeUnexpectedStop(stopWatcher.observe(system: .running, containers: freshContainers))
        noticePinnedChanges(pinnedWatcher.observe(
            systemRunning: true, containers: freshContainers, pinned: Set(pinnedContainerIDs)
        ))
        mergeStats(freshStats)
        recordHistory(at: Date())
        publishWidgetSnapshot()
        refreshDiskUsageIfDue()
    }

    /// How often the live poll rereads disk usage for the menu bar and widgets; it
    /// changes slowly and measuring it walks the container system's files.
    static let diskUsageInterval: TimeInterval = 60
    @ObservationIgnored private var lastDiskUsageRead: Date?
    /// The disk usage read the live poll started, if any; tests await it.
    @ObservationIgnored private(set) var diskUsageTask: Task<Void, Never>?

    /// Starts reading disk usage in the background when the last read is older than
    /// `diskUsageInterval`, so the poll isn't held up by it.
    private func refreshDiskUsageIfDue(now: Date = Date()) {
        if let last = lastDiskUsageRead, now.timeIntervalSince(last) < Self.diskUsageInterval { return }
        lastDiskUsageRead = now
        diskUsageTask = Task { await loadDiskUsage() }
    }

    /// Posts a notice for `stop` when the user turned them on, with the last few log
    /// lines of each container named on its own (the runtime keeps no exit code).
    private func noticeUnexpectedStop(_ stop: UnexpectedStop?) {
        guard let stop, let notifier = stopNotifier, notifier.isEnabled else { return }
        stopNoticeTask = Task {
            var tails: [String: [String]] = [:]
            if case .containers(let ids) = stop, ids.count <= 2 {
                for id in ids {
                    // A removed (--rm) container has no log left to read.
                    if let chunk = try? await runtime.readLog(id: id, source: .output, after: nil, tail: 3) {
                        tails[id] = chunk.lines + [chunk.partialLine].compactMap { $0 }
                    }
                }
            }
            notifier.post(StopNotice.notices(for: stop, logTails: tails))
        }
    }

    /// Notifies pinned containers that started or stopped without the app, when that
    /// Settings toggle is on. A stop the unexpected-stop notice already covers isn't
    /// told twice.
    private func noticePinnedChanges(_ changes: [PinnedChange]) {
        guard !changes.isEmpty, let notifier = stopNotifier, notifier.notifiesPinnedChanges else { return }
        let notices = changes
            .filter { $0.started || !notifier.isEnabled }
            .map(\.notice)
        if !notices.isEmpty { notifier.post(notices) }
    }

    /// The app is about to start, stop, delete or recreate these containers, so the
    /// change isn't reported as unexpected.
    func expectChange(of ids: some Sequence<String>) {
        let ids = Array(ids)
        stopWatcher.expectStop(of: ids)
        pinnedWatcher.expectChange(of: ids)
    }

    /// Starts the container with `id`, if it's still listed (a notice's Start button).
    func start(id: String) async {
        guard let container = containers.first(where: { $0.id == id }) else { return }
        await start(container)
    }

    // MARK: Widgets

    /// Hands the widgets the current state (see `WidgetBridge`).
    func publishWidgetSnapshot(force: Bool = false) {
        widgetBridge.publish(
            .make(status: systemStatus, containers: containers, statsHistory: statsHistory,
                  systemHistory: systemStatsHistory, diskUsage: diskUsage),
            force: force
        )
    }

    /// Carries out start, stop and refresh taps from the widgets, then updates them.
    func perform(_ requests: [WidgetRequest]) async {
        for request in requests {
            switch request.kind {
            case .start:
                if let container = containers.first(where: { $0.id == request.containerID }) {
                    await start(container)
                }
            case .stop:
                if let container = containers.first(where: { $0.id == request.containerID }) {
                    await stop(container)
                }
            case .refresh:
                await refresh(quiet: true)
            }
        }
        publishWidgetSnapshot(force: true)
    }

    /// Appends the merged `stats` to each container's history and the system history.
    private func recordHistory(at now: Date) {
        let columns = LivePollPace.columns(elapsed: lastHistoryRecord.map { now.timeIntervalSince($0) })
        lastHistoryRecord = now
        let cpus = Dictionary(containers.map { ($0.id, $0.cpus ?? 1) }, uniquingKeysWith: { first, _ in first })
        var history = statsHistory.filter { id, _ in stats.contains { $0.id == id } }
        for entry in stats {
            history[entry.id, default: ContainerStatsHistory()].record(
                entry, cpus: cpus[entry.id], at: now, columns: columns
            )
        }
        statsHistory = history

        let host = HostHardware.current
        let combined = SystemStatsHistory.combine(stats, hostCores: host.cores)
        systemStatsHistory.record(
            cpuPercent: combined.cpuPercent,
            memoryBytes: combined.memoryBytes,
            memoryAllocatedBytes: combined.memoryAllocatedBytes,
            hostMemoryBytes: host.memoryBytes,
            columns: columns
        )
    }

    func refreshStats() async {
        do {
            let freshStats = try await runtime.stats(id: nil)
            mergeStats(freshStats)
            // Re-run in-use marking so images reflect the latest container list.
            images = Self.markInUse(images, containers: containers)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Resets the compose availability probe so the next `refresh()` re-checks the binary.
    ///
    /// Call this from Settings when the user changes the `containerComposeCLIPath` preference,
    /// or from the install-prompt Retry button.
    /// The setup window is about to stop the system to update it: not an unexpected stop.
    func expectSystemStop() {
        stopWatcher.expectSystemStop()
    }

    /// Ids of the running containers, for the setup window's warning before it stops the system.
    func runningContainerIDsForSetup() -> [String] {
        runningContainers.map(\.id)
    }

    /// After the setup window installed, updated, started or stopped something.
    func toolchainChanged() async {
        composeAvailable = nil
        composeVersion = nil
        await refresh(quiet: true)
        await loadAboutVersions()
    }

    func reprobeCompose() async {
        composeAvailable = nil
        composeVersion = nil
        await refresh(quiet: true)
    }

    // MARK: Stats merge

    /// Merges freshly-fetched stats into `self.stats` and `self.containers`, computing
    /// CPU % from the delta against the previous sample stored in `cpuSamples`.
    ///
    /// Extracted as a named method so it is exercised by the same path whether the
    /// caller is a quiet or non-quiet refresh.
    private func mergeStats(_ freshStats: [ContainerStats]) {
        let now = Date()
        let currentIDs = Set(freshStats.map(\.id))

        // Prune vanished container ids from the previous-sample store.
        cpuSamples = cpuSamples.filter { currentIDs.contains($0.key) }

        // Build the merged stats array.
        stats = freshStats.map { raw in
            Self.mergedEntry(
                raw: raw,
                previousSamples: cpuSamples,
                now: now
            )
        }

        // Record new samples for the next cycle.
        for raw in freshStats {
            if let usec = raw.cpuUsageUsec {
                cpuSamples[raw.id] = (usec: usec, time: now)
            }
        }

        // Propagate cpuText / memoryText back into containers so table columns update.
        let statsMap = Dictionary(uniqueKeysWithValues: stats.map { ($0.id, $0) })
        containers = containers.map { c in
            guard let entry = statsMap[c.id] else { return c }
            var m = c
            // CPU text: formatted percentage, or "–" for the first sample.
            m.cpuPercent = entry.cpuPercent
            if let pct = entry.cpuPercent {
                m.cpuText = String(format: "%.1f%%", pct)
            } else {
                m.cpuText = "–"
            }
            // Memory text: usage portion only (e.g. "24.3 MB"), from the stats entry.
            if let usageBytes = entry.memoryUsageBytes {
                m.memoryUsageBytes = usageBytes
                let formatter = ByteCountFormatter()
                formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
                formatter.countStyle = .binary
                m.memoryText = formatter.string(fromByteCount: Int64(usageBytes))
            }
            return m
        }
    }

    /// A fresh container list with the CPU and memory figures of `previous` copied onto
    /// the containers that are still running, since the list itself carries none.
    nonisolated static func carryingStats(
        into fresh: [ContainerSummary], from previous: [ContainerSummary]
    ) -> [ContainerSummary] {
        let byID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return fresh.map { container in
            guard container.state == .running, let old = byID[container.id], old.state == .running else {
                return container
            }
            var merged = container
            merged.cpuPercent = merged.cpuPercent ?? old.cpuPercent
            merged.cpuText = merged.cpuText ?? old.cpuText
            merged.memoryUsageBytes = merged.memoryUsageBytes ?? old.memoryUsageBytes
            merged.memoryText = merged.memoryText ?? old.memoryText
            return merged
        }
    }

    /// Pure, testable helper: builds one merged `ContainerStats` entry.
    ///
    /// - Parameters:
    ///   - raw: The freshly-decoded stats entry.
    ///   - previousSamples: The caller's previous-sample dictionary (read-only).
    ///   - now: The wall-clock instant of this sample (injected for testability).
    /// - Returns: A stats entry with `cpuPercent` and `cpuText` computed from the delta,
    ///   or `cpuPercent == nil` and `cpuText == "–"` for the first sample.
    nonisolated static func mergedEntry(
        raw: ContainerStats,
        previousSamples: [String: (usec: Int64, time: Date)],
        now: Date
    ) -> ContainerStats {
        var entry = raw

        // CPU %: requires a previous sample for the same container.
        if let currentUsec = raw.cpuUsageUsec,
           let previous = previousSamples[raw.id] {
            let elapsed = now.timeIntervalSince(previous.time)
            entry.cpuPercent = Self.cpuPercent(
                currentUsec: currentUsec,
                previousUsec: previous.usec,
                elapsedSeconds: elapsed
            )
        } else {
            entry.cpuPercent = nil
        }

        return entry
    }

    /// Computes CPU usage percentage from a cumulative-microsecond delta.
    ///
    /// Formula: `(deltaUsec / 1_000_000) / elapsedSeconds × 100`
    /// Result can exceed 100 % on multi-CPU hosts — that is intentional.
    ///
    /// - Parameters:
    ///   - currentUsec: Cumulative CPU microseconds at the current sample.
    ///   - previousUsec: Cumulative CPU microseconds at the previous sample.
    ///   - elapsedSeconds: Wall-clock seconds between the two samples.
    /// - Returns: CPU usage percentage, or `nil` if elapsed time is zero or negative.
    nonisolated static func cpuPercent(
        currentUsec: Int64,
        previousUsec: Int64,
        elapsedSeconds: TimeInterval
    ) -> Double? {
        guard elapsedSeconds > 0 else { return nil }
        let deltaUsec = currentUsec - previousUsec
        return (Double(deltaUsec) / 1_000_000.0) / elapsedSeconds * 100.0
    }

    // MARK: In-use computation

    /// Marks each image as in-use when at least one container references it.
    ///
    /// The match is an exact string comparison between `ImageSummary.reference`
    /// and `ContainerSummary.imageReference`.  A container whose `imageReference`
    /// is `nil` never matches any image.
    ///
    /// This is a pure, `nonisolated` helper so it can be exercised in tests
    /// without a view-model instance (same pattern as `cpuPercent`/`mergedEntry`).
    ///
    /// - Parameters:
    ///   - images: The freshly-decoded image list.
    ///   - containers: The current container list (may include stopped containers).
    /// - Returns: A copy of `images` with `isInUse` set correctly for each element.
    nonisolated static func markInUse(
        _ images: [ImageSummary],
        containers: [ContainerSummary]
    ) -> [ImageSummary] {
        // Build a set of all non-nil image references for O(1) lookup.
        let usedRefs = Set(containers.compactMap(\.imageReference))
        return images.map { image in
            var m = image
            m.isInUse = usedRefs.contains(image.reference)
            return m
        }
    }

    // MARK: Compose status derivation

    /// Derives the live status of each service in `project` by matching its explicit
    /// `container_name`, or the default `"<project.projectName>-<serviceName>"`,
    /// against `containers`.
    ///
    /// The match is **exact** — a project named `"web"` does NOT claim a container
    /// named `"web-app-cache"` from a different project.  A service with no matching
    /// container gets `state == nil` ("not created").
    ///
    /// This is a pure, `nonisolated` helper so it can be exercised in tests without
    /// a view-model instance (same pattern as `markInUse`).
    ///
    /// - Parameters:
    ///   - project: The compose project whose service list drives the output.
    ///   - containers: The current container list (may include stopped containers).
    /// - Returns: One `ComposeServiceStatus` per service, in `project.serviceNames` order.
    nonisolated static func serviceStatuses(
        for project: ComposeProject,
        containers: [ContainerSummary]
    ) -> [ComposeServiceStatus] {
        // Build a map for O(1) container lookup by id.
        let containerMap = Dictionary(uniqueKeysWithValues: containers.map { ($0.id, $0) })
        return project.serviceNames.map { serviceName in
            let expectedID = serviceContainerID(for: serviceName, in: project)
            let matchingContainer = containerMap[expectedID]
            return ComposeServiceStatus(
                id: expectedID,
                serviceName: serviceName,
                image: project.serviceImages[serviceName],
                state: matchingContainer?.state
            )
        }
    }

    nonisolated static func serviceContainerID(
        for serviceName: String,
        in project: ComposeProject
    ) -> String {
        project.serviceContainerNames[serviceName]
            ?? "\(project.projectName)-\(serviceName)"
    }

    // MARK: Duplicate project name detection

    /// Project names that appear on two or more non-missing compose projects.
    ///
    /// Two registered projects that share the same `projectName` derive identical
    /// container ids (`<project>-<service>`), causing silent container-id collisions.
    /// Missing-file stubs are excluded: they produce no containers so they cannot
    /// collide with anything.
    ///
    /// Computed as a convenience over `detectDuplicateProjectNames` so that SwiftUI
    /// views can read it as a plain property with no extra bookkeeping.
    /// `images` in the order chosen by clicking the images table headers.
    /// The images matching the search, in the order chosen by clicking the headers.
    var sortedImages: [ImageSummary] {
        let searched = images.filter { Self.matchesSearch(imageSearchText, $0.displayName, $0.reference) }
        return imageSortOrder.isEmpty ? searched : searched.sorted(using: imageSortOrder)
    }

    /// How many items a sidebar section lists, for its badge (searches aside).
    func count(of section: SidebarSection) -> Int {
        switch section {
        case .all: containers.count
        case .running: containers.filter { $0.state == .running }.count
        case .stopped: containers.filter { $0.state != .running }.count
        case .images: images.count
        case .volumes: volumes.count
        case .networks: networks.count
        case .compose: composeProjects.count
        case .system: 0
        }
    }

    /// The volumes matching the search, in the order chosen by clicking the headers.
    var sortedVolumes: [VolumeSummary] {
        let searched = volumes.filter { Self.matchesSearch(volumeSearchText, $0.name) }
        return volumeSortOrder.isEmpty ? searched : searched.sorted(using: volumeSortOrder)
    }

    var selectedVolume: VolumeSummary? {
        guard let selectedVolumeName else { return nil }
        return volumes.first { $0.name == selectedVolumeName }
    }

    /// The networks matching the search (name or subnet), in the order chosen by
    /// clicking the headers.
    var sortedNetworks: [NetworkSummary] {
        let searched = networks.filter { Self.matchesSearch(networkSearchText, $0.name, $0.ipv4Subnet) }
        return networkSortOrder.isEmpty ? searched : searched.sorted(using: networkSortOrder)
    }

    var selectedNetwork: NetworkSummary? {
        guard let selectedNetworkName else { return nil }
        return networks.first { $0.name == selectedNetworkName }
    }

    /// Compose projects as table rows, in the order chosen by clicking the headers.
    var composeProjectRows: [ComposeProjectRow] {
        let duplicates = duplicateProjectNames
        let matching = composeProjects.filter {
            Self.matchesSearch(composeSearchText, $0.displayName, $0.projectName)
        }
        let rows = matching.map { project in
            let statuses = project.isMissing
                ? []
                : Self.serviceStatuses(for: project, containers: containers)
            return ComposeProjectRow(
                project: project,
                runningCount: project.isMissing ? -1 : statuses.filter { $0.state == .running }.count,
                serviceCount: statuses.count,
                hasDuplicateName: !project.isMissing && duplicates.contains(project.projectName)
            )
        }
        return composeSortOrder.isEmpty ? rows : rows.sorted(using: composeSortOrder)
    }

    var duplicateProjectNames: Set<String> {
        Self.detectDuplicateProjectNames(composeProjects)
    }

    /// Pure, testable helper: returns the set of project names that appear on two or
    /// more non-missing projects in `projects`.
    ///
    /// - Parameter projects: The full compose project list to inspect.
    /// - Returns: Project names where the count of non-missing projects sharing that
    ///   name is ≥ 2.  Returns an empty set when there are no duplicates.
    nonisolated static func detectDuplicateProjectNames(_ projects: [ComposeProject]) -> Set<String> {
        var counts: [String: Int] = [:]
        for project in projects where !project.isMissing {
            counts[project.projectName, default: 0] += 1
        }
        return Set(counts.filter { $0.value >= 2 }.keys)
    }

    // MARK: Central error handler

    /// Routes runtime errors to the appropriate system-status / error-message state.
    /// Call from any action method's catch block for consistent behaviour.
    private func handle(_ error: Error) {
        if let runtimeError = error as? ContainerRuntimeError {
            switch runtimeError {
            case .cliNotFound:
                systemStatus = .unavailable
                errorMessage = nil
                containers = []
                stats = []
                images = []
                volumes = []
                networks = []
                // composeProjects comes from disk — do not clear it here.
                return
            case .systemNotRunning:
                systemStatus = .stopped
                errorMessage = nil
                containers = []
                stats = []
                images = []
                volumes = []
                networks = []
                // composeProjects comes from disk — do not clear it here.
                return
            case .composeCLINotFound:
                // Mark compose as unavailable without touching container/system state.
                composeAvailable = false
                return
            default:
                break
            }
        }
        errorMessage = error.localizedDescription
    }

    /// Every line the Logs tab shows, including a line still being written.
    var logText: String {
        (logLines + (logPartialLine.map { [$0] } ?? [])).joined(separator: "\n")
    }

    /// Starts the Logs tab over: the next read fetches the tail again.
    func resetLogs() {
        logLines = []
        logPartialLine = nil
        logOffset = nil
        hasReadLog = false
        logGeneration += 1
    }

    /// Reads what the selected log gained since the last read (the last 1,000 lines
    /// the first time) and appends it.  Does nothing while paused.
    /// - Parameter quiet: when `true` (background polling), failures keep the
    ///   current text and never touch `errorMessage`, so a transient hiccup doesn't
    ///   raise the error banner every poll.
    func followLogs(_ container: ContainerSummary, quiet: Bool = false) async {
        guard !isLogPaused else { return }
        let source = logSource
        let offset = logOffset
        do {
            let chunk = try await runtime.readLog(id: container.id, source: source, after: offset, tail: 1_000)
            // The owning `.task(id:)` is cancelled when the selection changes, and the
            // source may have changed meanwhile: drop a late result.
            guard !Task.isCancelled, source == logSource, offset == logOffset,
                  selectedContainerID == container.id else { return }
            if chunk.restarted {
                logLines = []
                logGeneration += 1
            }
            logLines.append(contentsOf: chunk.lines)
            if logLines.count > Self.logLineLimit {
                logLines.removeFirst(logLines.count - Self.logLineLimit)
                // Dropping lines from the top changes the text before the end.
                logGeneration += 1
            }
            logPartialLine = chunk.partialLine
            logOffset = chunk.offset
            hasReadLog = true
            if !quiet { errorMessage = nil }
        } catch is CancellationError {
            // Selection changed mid-load — nothing to report.
        } catch {
            if source == logSource, selectedContainerID == container.id { hasReadLog = true }
            if !quiet { errorMessage = error.localizedDescription }
        }
    }

    /// `logLines` matching `query` (case-insensitive), or all of them for an empty query.
    nonisolated static func filterLog(_ lines: [String], matching query: String) -> [String] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return lines }
        return lines.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    func inspect(_ container: ContainerSummary) async {
        do {
            let result = try await runtime.inspect(id: container.id)
            // The selection may have moved on while this was in flight.
            guard selectedContainerID == container.id else { return }
            inspection = result
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func start(_ container: ContainerSummary) async {
        expectChange(of: [container.id])
        do {
            try await runtime.start(id: container.id)
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    func stop(_ container: ContainerSummary) async {
        expectChange(of: [container.id])
        do {
            try await runtime.stop(id: container.id)
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    func kill(_ container: ContainerSummary) async {
        expectChange(of: [container.id])
        do {
            try await runtime.kill(id: container.id)
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    func delete(_ container: ContainerSummary) async {
        expectChange(of: [container.id])
        do {
            try await runtime.delete(id: container.id)
            if selectedContainerID == container.id {
                selectedContainerID = nil
            }
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    func startSystem() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await runtime.startSystem()
            errorMessage = nil
        } catch {
            handle(error)
            return
        }
        // Use quiet refresh so startSystem retains sole ownership of isLoading
        // for the entire operation, avoiding a false→true→false flicker at the
        // refresh boundary.
        await refresh(quiet: true)
    }

    /// Reads the container system's settings. Only a running system reports where its
    /// configuration lives, so a stopped one leaves `systemSettings` nil without an error.
    func loadSystemSettings() async {
        defer { systemSettingsRevision += 1 }
        do {
            systemSettings = try await runtime.systemSettings()
            systemSettingsError = nil
        } catch ContainerRuntimeError.systemNotRunning, ContainerRuntimeError.cliNotFound {
            systemSettings = nil
            systemSettingsError = nil
        } catch is CancellationError {
            return
        } catch {
            systemSettings = nil
            systemSettingsError = error.localizedDescription
        }
    }

    /// Reads `container system df`. A stopped system leaves it nil without an error.
    func loadDiskUsage() async {
        do {
            diskUsage = try await runtime.diskUsage()
            diskUsageError = nil
        } catch let error as ContainerRuntimeError where error.isSystemUnavailable {
            diskUsage = nil
            diskUsageError = nil
        } catch is CancellationError {
            return
        } catch {
            diskUsage = nil
            diskUsageError = error.localizedDescription
        }
    }

    func loadDNSDomains() async {
        do {
            dnsDomains = try await runtime.listDNSDomains()
        } catch is CancellationError {
            return
        } catch {
            dnsError = error.localizedDescription
        }
    }

    /// Creates a local DNS domain as an administrator. Cancelling the password
    /// prompt changes nothing and shows no error.
    func createDNSDomain(_ domain: String) async {
        await changeDNS { try await self.runtime.createDNSDomain(domain) }
    }

    /// Deletes a local DNS domain as an administrator.
    func deleteDNSDomain(_ domain: String) async {
        await changeDNS { try await self.runtime.deleteDNSDomain(domain) }
    }

    private func changeDNS(_ change: @escaping @MainActor () async throws -> Void) async {
        isChangingDNS = true
        defer { isChangingDNS = false }
        do {
            try await change()
            dnsError = nil
        } catch is CancellationError {
            dnsError = nil
        } catch {
            dnsError = error.localizedDescription
        }
        await loadDNSDomains()
    }

    // MARK: Image updates

    /// What the registry last said about `image` as it is now; nil when it hasn't
    /// been asked since the image last changed.
    func updateOutcome(for image: ImageSummary) -> ImageUpdateCheck.Outcome? {
        ImageUpdates.outcome(for: image, in: imageUpdateChecks)
    }

    /// Whether `container` runs an older image than the newest one known for its reference.
    func freshness(of container: ContainerSummary) -> ContainerImageFreshness {
        ImageUpdates.freshness(of: container, images: images, checks: imageUpdateChecks)
    }

    /// Images whose registry has a newer image for their tag.
    var imagesWithUpdates: [ImageSummary] {
        images.filter { updateOutcome(for: $0) == .updateAvailable }
    }

    /// Starts a background check when it's on and the last one is old enough.
    private func checkImageUpdatesIfDue(now: Date = Date()) {
        guard checksImageUpdatesInBackground,
              UserDefaults.standard.object(forKey: Self.imageUpdateChecksKey) as? Bool ?? true,
              !isCheckingImageUpdates,
              ImageUpdates.isCheckDue(lastCheck: lastImageUpdateCheck, now: now)
        else { return }
        Task { await checkImageUpdates(userInitiated: false) }
    }

    /// Asks each pulled, tagged image's registry whether the tag names a newer image,
    /// four at a time. Only a check the user asked for may show a Keychain prompt
    /// for a login another program saved. Checking replaces earlier answers, so a
    /// registry that stopped answering doesn't leave an old "update available".
    func checkImageUpdates(userInitiated: Bool = true) async {
        guard !isCheckingImageUpdates else { return }
        isCheckingImageUpdates = true
        defer { isCheckingImageUpdates = false }
        lastImageUpdateCheck = Date()

        let references = images.filter(ImageUpdates.isCheckable).map(\.reference)
        let runtime = self.runtime
        var results: [String: ImageUpdateCheck] = [:]
        await withTaskGroup(of: (String, ImageUpdateCheck?).self) { group in
            var pending = references.makeIterator()
            func addNext() {
                guard let reference = pending.next() else { return }
                group.addTask {
                    (reference, try? await runtime.checkImageUpdate(reference: reference, allowKeychainPrompt: userInitiated))
                }
            }
            for _ in 0..<4 { addNext() }
            for await (reference, check) in group {
                if let check { results[reference] = check }
                addNext()
            }
        }
        imageUpdateChecks = results
    }

    /// Pulls the newer image for `image`'s tag, then checks it again so its badge clears.
    @discardableResult
    func pullUpdate(for image: ImageSummary) async -> Bool {
        guard await pullImage(reference: image.reference) else { return false }
        if let check = try? await runtime.checkImageUpdate(reference: image.reference, allowKeychainPrompt: true) {
            imageUpdateChecks[image.reference] = check
        }
        return true
    }

    /// Recreates `container` from its own settings with the newest image for its
    /// reference (pulled first when `pullFirst`), with the steps in `containerRecreation`.
    ///
    /// - Returns: Why it failed, or nil when it worked.
    func recreate(_ container: ContainerSummary, pullFirst: Bool) async -> String? {
        guard containerRecreation == nil else { return "Another container is being recreated." }
        let id = container.id
        completionNotifier?.prepare()
        containerRecreation = ContainerRecreation(id: id, phase: pullFirst ? .pulling : .preparing)
        defer { containerRecreation = nil }
        expectChange(of: [id])
        let phase: @Sendable (ContainerRecreation.Phase) -> Void = { [weak self] phase in
            Task { @MainActor in
                guard self?.containerRecreation?.id == id else { return }
                self?.containerRecreation?.phase = phase
                if phase != .pulling { self?.containerRecreation?.progress = nil }
            }
        }
        let progress: ImageProgressHandler = { [weak self] update in
            Task { @MainActor in
                guard self?.containerRecreation?.id == id, self?.containerRecreation?.phase == .pulling else { return }
                self?.containerRecreation?.progress = update
            }
        }
        do {
            try await runtime.recreateContainer(id: id, pullFirst: pullFirst, phase: phase, progress: progress)
        } catch is CancellationError {
            return nil
        } catch {
            await refresh(quiet: true)
            return error.localizedDescription
        }
        await refresh(quiet: true)
        if pullFirst, let reference = container.imageReference,
           let check = try? await runtime.checkImageUpdate(reference: reference, allowKeychainPrompt: true) {
            imageUpdateChecks[reference] = check
        }
        await report(CompletionNotice(
            identifier: "recreated-\(id)",
            title: "Container recreated",
            body: "Recreated \(container.name) with the latest \(container.image)",
            containerID: id
        ), in: \.imageActionResult)
        return nil
    }

    // MARK: Registry logins

    func loadRegistryLogins() async {
        do {
            registryLogins = try await runtime.listRegistryLogins()
            registryError = nil
        } catch is CancellationError {
            return
        } catch {
            registryError = error.localizedDescription
        }
    }

    /// Checks `username` and `password` with the registry and saves them, like
    /// `container registry login`. `host` may be typed loosely (`https://ghcr.io/`,
    /// `docker.io`); it's normalized first.
    ///
    /// - Returns: Why signing in failed, or nil when it worked.
    func signInToRegistry(host: String, username: String, password: String) async -> String? {
        guard let host = RegistryHost.normalized(host) else {
            return "“\(host.trimmingCharacters(in: .whitespaces))” isn't a registry host name, e.g. ghcr.io or localhost:5000."
        }
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty else {
            return "Enter a username and a password or access token."
        }
        do {
            try await runtime.signInToRegistry(host: host, username: username, password: password)
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
        await loadRegistryLogins()
        return nil
    }

    /// Deletes the saved login for `host`, like `container registry logout`.
    func signOutOfRegistry(host: String) async {
        var failure: String?
        do {
            try await runtime.signOutOfRegistry(host: host)
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
        await loadRegistryLogins()
        // After the reload, which clears the error when the list reads fine.
        if let failure { registryError = failure }
    }

    /// Saves `edit` to `config.toml`, then reloads the settings so they show the new
    /// value and the restart prompt.
    func updateSystemSetting(_ edit: SystemSettingEdit) async {
        do {
            try await runtime.updateSystemSettings([edit])
            systemSettingsSaveError = nil
        } catch {
            systemSettingsSaveError = error.localizedDescription
        }
        await loadSystemSettings()
    }

    /// Stops and starts the container system so it loads the edited `config.toml`.
    /// Running containers are stopped with it.
    func restartSystem() async {
        isLoading = true
        defer { isLoading = false }
        stopWatcher.expectSystemStop()
        do {
            try await runtime.stopSystem()
            try await runtime.startSystem()
            errorMessage = nil
        } catch {
            handle(error)
        }
        await refresh(quiet: true)
        await loadSystemSettings()
    }

    func stopSystem() async {
        stopWatcher.expectSystemStop()
        do {
            try await runtime.stopSystem()
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    func select(_ container: ContainerSummary) {
        selectedContainerID = container.id
    }

    func openShell(_ container: ContainerSummary) {
        guard let command = TerminalLauncher.shellCommand(forContainerID: container.id) else {
            errorMessage = "Cannot open a shell for container \"\(container.id)\": invalid identifier."
            return
        }
        TerminalLauncher.open(command: command)
    }

    // MARK: Prune

    /// What a prune of `kind` would delete, with sizes, for the confirmation sheet.
    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview {
        try await runtime.prunePreview(kind)
    }

    /// Deletes what `preview` listed and puts what was freed in `pruneSummary`.
    ///
    /// Stopped containers go first, one by one, so only what the user confirmed goes:
    /// one started since the preview fails to delete and is reported, one already gone
    /// is skipped.  Volumes follow, skipping any whose containers weren't all deleted.
    /// Dangling images go through `pruneImages()`, which reports the space it
    /// actually reclaimed; then the other platforms' unpacked copies of images that stay.
    func prune(_ preview: PrunePreview) async {
        completionNotifier?.prepare()
        var result = PruneResult()
        var failed: [String] = []
        var deletedContainers: Set<String> = []

        func attempt(_ candidate: PruneCandidate, _ body: () async throws -> Void) async throws -> Bool {
            do {
                try await body()
                result.freedBytes += candidate.sizeBytes ?? 0
                return true
            } catch ContainerRuntimeError.notFound {
                return false
            } catch let error as ContainerRuntimeError
                where error.isSystemUnavailable {
                throw error
            } catch {
                failed.append(candidate.name)
                return false
            }
        }

        do {
            for candidate in preview.candidates(in: .containers) {
                if try await attempt(candidate, { try await runtime.delete(id: candidate.id) }) {
                    result.containers += 1
                    deletedContainers.insert(candidate.id)
                }
            }
            for candidate in preview.candidates(in: .volumes) {
                guard candidate.requires.isSubset(of: deletedContainers) else {
                    failed.append(candidate.name)
                    continue
                }
                if try await attempt(candidate, { try await runtime.deleteVolume(name: candidate.name) }) {
                    result.volumes += 1
                }
            }
            for candidate in preview.candidates(in: .networks) {
                guard candidate.requires.isSubset(of: deletedContainers) else {
                    failed.append(candidate.name)
                    continue
                }
                if try await attempt(candidate, { try await runtime.deleteNetwork(name: candidate.name) }) {
                    result.networks += 1
                }
            }
            let images = preview.candidates(in: .images)
            if preview.kind == .unusedImages {
                // Tagged images too: delete exactly the ones listed, one by one.
                for candidate in images {
                    if try await attempt(candidate, { try await runtime.deleteImage(reference: candidate.id) }) {
                        result.images += 1
                    }
                }
            } else if !images.isEmpty {
                do {
                    result.freedBytes += try await runtime.pruneImages()
                    result.images = images.count
                } catch let error as ContainerRuntimeError
                    where error.isSystemUnavailable {
                    throw error
                } catch {
                    failed.append("dangling images")
                }
            }
            for candidate in preview.candidates(in: .platforms) {
                if try await attempt(candidate, {
                    try await runtime.removeImagePlatforms(reference: candidate.id, platforms: candidate.platforms)
                }) {
                    result.platformImages += 1
                }
            }
        } catch {
            handle(error)
            return
        }

        await refresh()
        if selectedContainer == nil { selectedContainerID = nil }
        if selectedVolume == nil { selectedVolumeName = nil }
        if selectedNetwork == nil { selectedNetworkName = nil }
        if selectedImage == nil { selectedImageID = nil }
        // After the refresh, which clears `errorMessage` when it succeeds.
        if result.isEmpty {
            pruneSummary = nil
        } else {
            await report(CompletionNotice(
                identifier: "prune",
                title: "Prune finished",
                body: result.summary,
                section: Self.pruneSection(preview.kind)
            ), in: \.pruneSummary)
        }
        if !failed.isEmpty {
            errorMessage = "Couldn't delete \(failed.joined(separator: ", "))."
        }
    }

    /// The page that lists what a prune of `kind` deleted from.
    nonisolated static func pruneSection(_ kind: PruneKind) -> SidebarSection {
        switch kind {
        case .stoppedContainers: .stopped
        case .unusedVolumes: .volumes
        case .unusedNetworks: .networks
        case .danglingImages, .unusedImages: .images
        case .everything: .all
        }
    }

    // MARK: Image actions

    /// Loads `container image inspect` for `image` into `imageInspection`.
    ///
    /// Read-only: errors set `errorMessage` directly (same pattern as `inspect(_:)`),
    /// not via `handle(_:)`, because a failed inspect should not alter system status.
    func inspectImage(_ image: ImageSummary) async {
        do {
            let inspection = try await runtime.inspectImage(reference: image.reference)
            // The selection may have moved on while this was loading.
            guard selectedImageID == image.id else { return }
            imageInspection = inspection
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Deletes `image` from the local store.
    ///
    /// Clears the selection when it was pointing to the deleted image, then
    /// triggers a full refresh so the list and in-use flags are up to date.
    func deleteImage(_ image: ImageSummary) async {
        do {
            try await runtime.deleteImage(reference: image.reference)
            if selectedImageID == image.id {
                selectedImageID = nil
            }
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    // MARK: Image transfer actions

    /// Pulls `reference` with progress in `imageTransfer`, then selects the image.
    /// Returns `false` when the reference doesn't look like one or the pull failed.
    @discardableResult
    func pullImage(reference rawReference: String) async -> Bool {
        let reference = rawReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ImageReferenceInput.isPlausible(reference) else {
            errorMessage = "“\(reference)” isn't an image reference, e.g. nginx:latest or ghcr.io/owner/app:1.0"
            return false
        }
        let pulled: String? = await transfer("Pulling \(reference)") { progress in
            try await self.runtime.pullImage(reference: reference, progress: progress)
        }
        guard let pulled else { return false }
        await report(imageNotice("pull", "Pull finished", "Pulled \(Self.shortReference(pulled))"), in: \.imageActionResult)
        await refresh()
        selectedImageID = images.first { $0.reference == pulled }?.id
        return true
    }

    /// Gives `image` the name `newReference`; selects the new name.
    @discardableResult
    func tagImage(_ image: ImageSummary, as rawReference: String) async -> Bool {
        let newReference = rawReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ImageReferenceInput.isPlausible(newReference) else {
            errorMessage = "“\(newReference)” isn't an image reference, e.g. myregistry.local/app:1.0"
            return false
        }
        do {
            let tagged = try await runtime.tagImage(reference: image.reference, as: newReference)
            errorMessage = nil
            imageActionResult = "Tagged \(Self.shortReference(image.reference)) as \(Self.shortReference(tagged))"
            await refresh()
            selectedImageID = images.first { $0.reference == tagged }?.id
            return true
        } catch {
            handle(error)
            return false
        }
    }

    /// Pushes `image` to its registry with progress in `imageTransfer`.
    @discardableResult
    func pushImage(_ image: ImageSummary) async -> Bool {
        let pushed: Void? = await transfer("Pushing \(Self.shortReference(image.reference))") { progress in
            try await self.runtime.pushImage(reference: image.reference, progress: progress)
        }
        guard pushed != nil else { return false }
        await report(imageNotice("push", "Push finished", "Pushed \(Self.shortReference(image.reference))"), in: \.imageActionResult)
        return true
    }

    /// Saves `images` to a tar archive at `url`.
    @discardableResult
    func saveImages(_ images: [ImageSummary], to url: URL) async -> Bool {
        guard !images.isEmpty else { return false }
        let saved: Void? = await transfer("Saving to \(url.lastPathComponent)") { _ in
            try await self.runtime.saveImages(references: images.map(\.reference), to: url)
        }
        guard saved != nil else { return false }
        let names = images.count == 1 ? Self.shortReference(images[0].reference) : "\(images.count) images"
        await report(imageNotice("save", "Save finished", "Saved \(names) to \(url.lastPathComponent)"), in: \.imageActionResult)
        return true
    }

    /// Loads every image in the tar archive at `url`.
    @discardableResult
    func loadImages(from url: URL) async -> Bool {
        let loaded: [String]? = await transfer("Loading \(url.lastPathComponent)") { progress in
            try await self.runtime.loadImages(from: url, progress: progress)
        }
        guard let loaded else { return false }
        let summary = switch loaded.count {
        case 0: "\(url.lastPathComponent) held no images"
        case 1: "Loaded \(Self.shortReference(loaded[0]))"
        default: "Loaded \(loaded.count) images from \(url.lastPathComponent)"
        }
        await report(imageNotice("load", "Load finished", summary), in: \.imageActionResult)
        await refresh()
        if let first = loaded.first { selectedImageID = images.first { $0.reference == first }?.id }
        return true
    }

    /// Runs `work` as the current transfer, one at a time; nil when it failed (the
    /// error is shown) or another transfer is running.
    private func transfer<T: Sendable>(
        _ title: String,
        _ work: @escaping @Sendable (@escaping ImageProgressHandler) async throws -> T
    ) async -> T? {
        guard imageTransfer == nil else { return nil }
        completionNotifier?.prepare()
        let id = UUID()
        imageTransfer = ImageTransfer(id: id, title: title)
        defer { if imageTransfer?.id == id { imageTransfer = nil } }
        let progress: ImageProgressHandler = { [weak self] update in
            Task { @MainActor in
                guard self?.imageTransfer?.id == id else { return }
                self?.imageTransfer?.progress = update
            }
        }
        do {
            let value = try await work(progress)
            errorMessage = nil
            return value
        } catch {
            handle(error)
            return nil
        }
    }

    /// A finished image task's notice, opening the Images page when clicked.
    private func imageNotice(_ kind: String, _ title: String, _ body: String) -> CompletionNotice {
        CompletionNotice(identifier: "image-\(kind)", title: title, body: body, section: .images)
    }

    /// `docker.io/library/nginx:latest` → `nginx:latest`, as the Images page shows names.
    nonisolated static func shortReference(_ reference: String) -> String {
        for prefix in ["docker.io/library/", "docker.io/"] where reference.hasPrefix(prefix) {
            return String(reference.dropFirst(prefix.count))
        }
        return reference
    }

    // MARK: Volume actions

    /// Creates an empty volume named `name`. Returns `false` and sets `errorMessage`
    /// when it couldn't be created.
    @discardableResult
    func createVolume(named rawName: String) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        do {
            try await runtime.createVolume(name: name)
            errorMessage = nil
            await refresh()
            selectedVolumeName = name
            return true
        } catch {
            handle(error)
            return false
        }
    }

    func deleteVolume(_ volume: VolumeSummary) async {
        do {
            try await runtime.deleteVolume(name: volume.name)
            if selectedVolumeName == volume.name { selectedVolumeName = nil }
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    // MARK: Network actions

    /// Creates a network. `ipv4Subnet` nil lets the system pick one. Returns `false`
    /// and sets `errorMessage` when it couldn't be created.
    @discardableResult
    func createNetwork(named rawName: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        let subnet = ipv4Subnet?.trimmingCharacters(in: .whitespaces)
        do {
            try await runtime.createNetwork(name: name, mode: mode, ipv4Subnet: subnet?.isEmpty == false ? subnet : nil)
            errorMessage = nil
            await refresh()
            selectedNetworkName = name
            return true
        } catch {
            handle(error)
            return false
        }
    }

    func deleteNetwork(_ network: NetworkSummary) async {
        do {
            try await runtime.deleteNetwork(name: network.name)
            if selectedNetworkName == network.name { selectedNetworkName = nil }
            errorMessage = nil
            await refresh()
        } catch {
            handle(error)
        }
    }

    /// Switches the dashboard to the container `id` with it selected.
    func showContainer(id: String) {
        sidebarSelection = .all
        selectedContainerID = id
    }

    /// Opens what a widget's or notification's link points to:
    /// `container-app://container/<id>` selects that container (on the detail tab
    /// named by `?tab=`, e.g. `logs`); `container-app://dashboard/<page>` shows that
    /// sidebar page (e.g. `images`); `container-app://dashboard` just shows the dashboard.
    func open(_ url: URL) {
        guard url.scheme == WidgetShared.urlScheme else { return }
        if url.host() == "dashboard" {
            let page = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let section = SidebarSection(rawValue: page) { sidebarSelection = section }
            return
        }
        guard url.host() == "container" else { return }
        let id = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !id.isEmpty else { return }
        showContainer(id: id)
        let tab = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "tab" }?.value
        detailTab = tab.flatMap(ContainerDetailTab.init(rawValue:)) ?? .overview
    }

    // MARK: Compose actions

    /// Runs `container-compose up -d` for all services in `project`.
    ///
    /// The underlying work is launched in a fire-and-forget `Task` so image pulls
    /// (which can take minutes) do not block refresh or other UI interaction.
    /// On success, `lastComposeOutput` is set to the trimmed CLI stdout and a quiet
    /// refresh runs.  On failure, the quiet refresh runs first so container state is
    /// up to date before `errorMessage` is set — ensuring the error survives the refresh.
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func upProject(_ project: ComposeProject) -> Task<Void, Never> {
        upProject(project, rebuild: false, noCache: false)
    }

    /// Runs `container-compose up -d` for all services, with optional rebuild/no-cache.
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func upProject(_ project: ComposeProject, rebuild: Bool, noCache: Bool) -> Task<Void, Never> {
        composeAction(project) { progress in
            try await self.composeRuntime.up(
                project: project,
                services: [],
                rebuild: rebuild,
                noCache: noCache,
                progress: progress
            )
        }
    }

    /// Runs `container-compose build` for all services in `project`.
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func buildProject(_ project: ComposeProject) -> Task<Void, Never> {
        composeAction(project) { progress in
            try await self.composeRuntime.build(
                project: project,
                services: [],
                noCache: false,
                progress: progress
            )
        }
    }

    /// Runs `container-compose pull` for every enabled service in `project`.
    @discardableResult
    func pullProject(_ project: ComposeProject) -> Task<Void, Never> {
        composeAction(project) { progress in
            try await self.composeRuntime.pull(project: project, services: [], progress: progress)
        }
    }

    /// Runs `container-compose pull` for one service in `project`.
    @discardableResult
    func pullService(_ name: String, in project: ComposeProject) -> Task<Void, Never> {
        composeAction(project) { progress in
            try await self.composeRuntime.pull(project: project, services: [name], progress: progress)
        }
    }

    /// Stops all running containers for `project` by calling `ContainerRuntime.stop(id:)`
    /// on each matched container in dependency-aware stop order (dependents before
    /// their dependencies, reverse YAML order for services with no dependencies).
    ///
    /// Does NOT call `ComposeRuntime`: `container-compose down` stops services in file
    /// order, not dependency order (see `ComposeRuntime`).
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func downProject(_ project: ComposeProject) -> Task<Void, Never> {
        // Derive the running containers for this project in dependency-aware stop order.
        // Snapshot containers on the MainActor before crossing into the Task closure.
        let stopOrderNames = ComposeFileParser.stopOrder(
            serviceNames: project.serviceNames,
            dependencies: project.serviceDependencies
        )
        let statuses = Self.serviceStatuses(for: project, containers: containers)
        let statusMap = Dictionary(uniqueKeysWithValues: statuses.map { ($0.serviceName, $0) })
        let runningIDs = stopOrderNames
            .compactMap { status -> String? in
                guard statusMap[status]?.state == .running else { return nil }
                return statusMap[status]?.id
            }

        return composeAction(project) { _ in
            var stopped = 0
            for id in runningIDs {
                try await self.runtime.stop(id: id)
                stopped += 1
            }
            return stopped == 1 ? "Stopped 1 service" : "Stopped \(stopped) services"
        }
    }

    /// Runs `container-compose up -d` for a single service within `project`.
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func upService(_ name: String, in project: ComposeProject) -> Task<Void, Never> {
        composeAction(project) { progress in
            try await self.composeRuntime.up(
                project: project,
                services: [name],
                rebuild: false,
                noCache: false,
                progress: progress
            )
        }
    }

    /// Stops a single running service container, stopping its dependents first.
    ///
    /// Before stopping `name`, every running service in `project` that depends on it,
    /// directly or through others, is stopped, dependents before their dependencies.
    ///
    /// Does NOT call `ComposeRuntime` — see `downProject(_:)` for the rationale.
    ///
    /// - Returns: The underlying `Task` (discardable).  Tests may `await` it to observe
    ///   post-action state without polling.
    @discardableResult
    func downService(_ name: String, in project: ComposeProject) -> Task<Void, Never> {
        // Snapshot containers on the MainActor before crossing into the Task closure.
        let statuses = Self.serviceStatuses(for: project, containers: containers)
        let statusMap = Dictionary(uniqueKeysWithValues: statuses.map { ($0.serviceName, $0) })

        // Stop every running service that depends on this one, directly or through
        // others, dependents first, then the service itself.
        let stopOrder = ComposeFileParser.serviceStopOrder(
            for: name,
            serviceNames: project.serviceNames,
            dependencies: project.serviceDependencies
        )

        return composeAction(project) { _ in
            var stopped = 0
            for svc in stopOrder {
                if let status = statusMap[svc], status.state == .running {
                    try await self.runtime.stop(id: status.id)
                    stopped += 1
                }
            }
            return stopped == 1 ? "Stopped 1 service" : "Stopped \(stopped) services"
        }
    }

    // MARK: Compose action helper

    /// Shared scaffold for fire-and-forget compose actions that produce CLI output.
    ///
    /// Marks `project` as busy, launches a `Task`, and applies the error-visibility
    /// rule: on **success**, `lastComposeOutput` is set and a quiet refresh follows;
    /// on **failure**, the quiet refresh runs first (so the container list is up to
    /// date) and `handle(_:)` is called afterwards so the error message survives the
    /// refresh.  When the error is `.commandFailed`, its stderr is also stored in
    /// `lastComposeOutput` so the detail panel's Last Output section shows what the
    /// CLI printed.
    ///
    /// - Parameters:
    ///   - project: The compose project this action belongs to.
    ///   - work: An async throwing closure that shells out and returns trimmed stdout.
    /// - Returns: The underlying `Task` so call sites (e.g. unit tests) can `await`
    ///   completion without polling.  Production callers discard the return value.
    @discardableResult
    private func composeAction(
        _ project: ComposeProject,
        work: @escaping @Sendable (@escaping ComposeProgressHandler) async throws -> String
    ) -> Task<Void, Never> {
        guard !busyComposeProjects.contains(project.id) else {
            return Task {}
        }
        busyComposeProjects.insert(project.id)
        expectChange(of: Self.serviceStatuses(for: project, containers: []).map(\.id))
        lastComposeOutput = ""
        return Task {
            do {
                let output = try await work { output in
                    Task { @MainActor [weak self] in
                        guard let self, self.busyComposeProjects.contains(project.id) else { return }
                        self.lastComposeOutput = output
                    }
                }
                lastComposeOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
                errorMessage = nil
                expectChange(of: Self.serviceStatuses(for: project, containers: []).map(\.id))
                busyComposeProjects.remove(project.id)
                await refresh(quiet: true)
            } catch {
                // Refresh first so container state is fresh before setting errorMessage.
                expectChange(of: Self.serviceStatuses(for: project, containers: []).map(\.id))
                busyComposeProjects.remove(project.id)
                await refresh(quiet: true)
                // Surface the CLI stderr in the detail panel when available.
                if case .commandFailed(_, let stderr) = error as? ContainerRuntimeError {
                    lastComposeOutput = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                handle(error)
            }
        }
    }

    // MARK: Compose project management

    /// Registers the compose file at `url` and immediately reparses all projects.
    ///
    /// Does not touch containers — adding a project only updates the registered path list.
    func addComposeProject(url: URL) {
        composeStore.add(url)
        Task { await reloadComposeProjects() }
    }

    /// Takes the files and folders dropped on the dashboard window or the Dock icon,
    /// opened with Container from Finder or sent by a Finder service: checks them with
    /// `FileDropResolver` off the main actor, registers the compose files and shows the
    /// Compose page with the last one selected (one already registered is just
    /// selected), and opens the Build Image sheet filled in for the first Dockerfile.
    /// Why anything else was skipped goes in `fileDropNotice`.
    ///
    /// - Parameter kinds: What to take: compose files only for the Add Compose Project
    ///   service and Shortcuts action, Dockerfiles only for the Build Image service.
    /// - Returns: A `Task` with what was used and skipped, or nil when no file URL was
    ///   given.
    @discardableResult
    func openFiles(_ urls: [URL], kinds: FileDropResolver.Kinds = .all) -> Task<FileDropResolver.Outcome, Never>? {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return nil }
        fileDropGeneration += 1
        let generation = fileDropGeneration
        return Task {
            // Reading and parsing can be slow on a network volume.
            let outcome = await Task.detached(priority: .userInitiated) {
                FileDropResolver.resolve(fileURLs, kinds: kinds)
            }.value
            outcome.accepted.forEach(composeStore.add)
            if !outcome.accepted.isEmpty {
                await reloadComposeProjects()
            }
            // A newer drop landed while this one was reading: its notice, selection and
            // sheet win, but what this one found is still added.
            guard generation == fileDropGeneration else { return outcome }
            var notice = FileDropResolver.message(for: outcome)
            if let last = outcome.accepted.last {
                sidebarSelection = .compose
                selectedComposeProjectID = last.standardizedFileURL.path
            }
            if let dockerfile = outcome.dockerfiles.first {
                if !openBuildSheet(dockerfile: dockerfile) {
                    notice = "A build is running. Open the Build Image sheet again once it ends."
                }
            }
            fileDropNotice = notice
            return outcome
        }
    }

    // MARK: Run container

    /// Opens the Run Container sheet, filled in for `image` when one is given (unless a
    /// run is already going, which the sheet then shows).
    func openRunSheet(image: String? = nil) {
        isRunSheetPresented = true
        guard containerLaunch == nil else { return }
        runError = nil
        if let image {
            runDraft = ContainerRunDraft(
                image: Self.shortReference(image),
                existingNames: Set(containers.map(\.id))
            )
        }
    }

    /// Creates and starts a container from `request`, with progress in
    /// `containerLaunch`. On success closes the sheet, clears its fields and selects
    /// the new container; on failure keeps the sheet open with `runError`. One run at a
    /// time: returns nil without running while another goes.
    @discardableResult
    func runContainer(_ request: ContainerRunRequest) async -> String? {
        guard containerLaunch == nil else { return nil }
        let launchID = UUID()
        containerLaunch = ContainerLaunch(id: launchID, request: request)
        runError = nil
        defer { if containerLaunch?.id == launchID { containerLaunch = nil } }
        let progress: ImageProgressHandler = { [weak self] update in
            Task { @MainActor in
                guard self?.containerLaunch?.id == launchID else { return }
                self?.containerLaunch?.progress = update
            }
        }
        do {
            let id = try await runtime.runContainer(request, progress: progress)
            errorMessage = nil
            isRunSheetPresented = false
            runDraft = ContainerRunDraft()
            await refresh()
            if ![.all, .running].contains(sidebarSelection) { sidebarSelection = .all }
            selectedContainerID = id
            return id
        } catch {
            runError = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
            switch error as? ContainerRuntimeError {
            case .systemNotRunning, .cliNotFound: handle(error)
            default:
                // A hidden sheet can't show it; the dashboard's banner can.
                if !isRunSheetPresented { errorMessage = runError }
            }
            return nil
        }
    }

    // MARK: Builder

    /// Rereads the builder's status; clears it while the system isn't running.
    func loadBuilderStatus() async {
        guard systemStatus == .running else {
            builderStatus = nil
            builderStatusLoaded = false
            return
        }
        do {
            builderStatus = try await runtime.builderStatus()
            builderStatusLoaded = true
        } catch {
            builderError = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Starts the builder, recreating it with the system's current builder settings
    /// when they've changed.
    func startBuilder() async {
        await builderAction("Starting") {
            try await self.runtime.startBuilder { _ in }
        }
    }

    /// Stops the builder; the next build starts it again.
    func stopBuilder() async {
        expectChange(of: [BuilderStatus.containerID])
        await builderAction("Stopping") {
            try await self.runtime.stopBuilder()
        }
    }

    /// Deletes the builder (stopping it first); the next build creates it again.
    func deleteBuilder() async {
        expectChange(of: [BuilderStatus.containerID])
        await builderAction("Deleting") {
            try await self.runtime.deleteBuilder()
        }
    }

    /// Runs one builder action at a time, then rereads the builder and the containers
    /// (the builder is one of them).
    private func builderAction(_ title: String, _ work: @escaping @Sendable () async throws -> Void) async {
        guard builderAction == nil, imageBuild?.isRunning != true else { return }
        builderAction = title
        builderError = nil
        defer { builderAction = nil }
        do {
            try await work()
        } catch {
            builderError = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
            switch error as? ContainerRuntimeError {
            case .systemNotRunning, .cliNotFound: handle(error)
            default: break
            }
        }
        await refresh()
        await loadBuilderStatus()
    }

    // MARK: Image builds

    /// Opens the Build Image sheet, filled in for `dockerfile` when one is given, and
    /// shows the Images page. While a build runs the sheet shows it instead, and a
    /// Dockerfile isn't taken: returns false then.
    @discardableResult
    func openBuildSheet(dockerfile: URL? = nil) -> Bool {
        sidebarSelection = .images
        isBuildSheetPresented = true
        if imageBuild?.isRunning == true { return dockerfile == nil }
        // A finished build's output gives way to the form.
        imageBuild = nil
        if let dockerfile {
            buildDraft = ImageBuildDraft(dockerfile: dockerfile)
        }
        return true
    }

    /// Clears a finished build so the sheet shows the form again, keeping its fields.
    func dismissFinishedBuild() {
        guard imageBuild?.isRunning != true else { return }
        imageBuild = nil
    }

    /// Builds `request`, streaming its output into `imageBuild`; on success selects the
    /// new image on the Images page and reports it in `imageActionResult`. One build at
    /// a time: returns nil without building while another runs.
    ///
    /// - Returns: The built image's reference, or nil when it failed or was cancelled
    ///   (`imageBuild.status` says which).
    @discardableResult
    func buildImage(_ request: ImageBuildRequest) async -> String? {
        guard imageBuild?.isRunning != true else { return nil }
        completionNotifier?.prepare()
        let id = UUID()
        imageBuild = ImageBuild(id: id, request: request)
        // Events arrive on the builder's threads; a stream keeps them in order.
        let (stream, continuation) = AsyncStream.makeStream(of: ImageBuildEvent.self)
        let runtime = runtime
        let work = Task { () -> Result<String, any Error> in
            defer { continuation.finish() }
            do {
                return .success(try await runtime.buildImage(request) { continuation.yield($0) })
            } catch {
                return .failure(error)
            }
        }
        buildTask = work
        for await event in stream {
            guard imageBuild?.id == id else { continue }
            switch event {
            case .step(let step): imageBuild?.step = step
            case .output(let data): imageBuild?.output.feed(data)
            }
        }
        let result = await work.value
        if buildTask == work { buildTask = nil }
        // The build started (or recreated) the builder.
        await loadBuilderStatus()
        guard imageBuild?.id == id else { return nil }
        switch result {
        case .success(let reference):
            imageBuild?.status = .succeeded(reference: reference)
            rememberBuild(request, as: reference)
            await report(imageNotice("build", "Build finished", "Built \(Self.shortReference(reference))"), in: \.imageActionResult)
            errorMessage = nil
            await refresh()
            sidebarSelection = .images
            selectedImageID = images.first { $0.reference == reference }?.id
            return reference
        case .failure(let error):
            if work.isCancelled || error is CancellationError {
                imageBuild?.status = .cancelled
            } else {
                let message = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
                imageBuild?.status = .failed(message: message)
                // A stopped system also changes the dashboard, as any other call would.
                switch error as? ContainerRuntimeError {
                case .systemNotRunning, .cliNotFound: handle(error)
                default: break
                }
            }
            return nil
        }
    }

    /// Stops the running build; it ends as cancelled.
    func cancelBuild() {
        buildTask?.cancel()
    }

    /// Removes `project` from the registered path list and immediately refreshes the list.
    ///
    /// Clears `selectedComposeProjectID` when it pointed at the removed project.
    /// Does not touch containers.
    func removeComposeProject(_ project: ComposeProject) {
        composeStore.remove(id: project.id)
        if selectedComposeProjectID == project.id {
            selectedComposeProjectID = nil
        }
        Task { await reloadComposeProjects() }
    }

    /// Reparses all registered compose files from disk and updates `composeProjects`.
    ///
    /// A lighter-weight alternative to a full `refresh()` — only the compose section
    /// is updated, leaving containers, images, and stats unchanged.
    private func reloadComposeProjects() async {
        let paths = composeStore.paths()
        let projects: [ComposeProject] = await Task.detached(priority: .utility) {
            paths.map { path -> ComposeProject in
                let fileURL = URL(fileURLWithPath: path)
                do {
                    return try ComposeFileParser.load(fileURL: fileURL)
                } catch {
                    let folderURL = fileURL.deletingLastPathComponent()
                    let projectName = ComposeFileParser.projectName(name: nil, folderURL: folderURL)
                    var stub = ComposeProject(
                        id: path,
                        fileURL: fileURL,
                        projectName: projectName,
                        displayName: folderURL.lastPathComponent,
                        serviceNames: [],
                        serviceImages: [:]
                    )
                    stub.isMissing = true
                    return stub
                }
            }
        }.value
        composeProjects = withActiveProfiles(projects)
    }

    /// `projects` with each one's saved profiles turned on (only profiles its compose
    /// file still declares).
    private func withActiveProfiles(_ projects: [ComposeProject]) -> [ComposeProject] {
        projects.map { project in
            var project = project
            let declared = Set(project.profiles)
            project.activeProfiles = composeStore.activeProfiles(for: project.id).filter(declared.contains)
            return project
        }
    }

    /// Turns `profile` on or off for `project`, saved for next time.
    func setProfile(_ profile: String, active: Bool, in project: ComposeProject) {
        var profiles = composeStore.activeProfiles(for: project.id).filter { $0 != profile }
        if active { profiles.append(profile) }
        composeStore.setActiveProfiles(profiles.sorted(), for: project.id)
        composeProjects = withActiveProfiles(composeProjects)
    }
}

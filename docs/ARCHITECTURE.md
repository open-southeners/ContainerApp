# How Container works

An overview for contributors. [CONTRIBUTING.md](../CONTRIBUTING.md) covers building and testing;
[CLAUDE.md](../CLAUDE.md) goes into each subsystem in depth.

## Talking to the container system

Container talks to the installed container system directly through Apple's own Swift client
library (`ContainerAPIClient`, the one the `container` CLI is built on), so containers, images and
stats are shared with the CLI and `container-compose`. Apple's `container` must still be installed:
the apiserver isn't bundled, and the app runs `container system start`/`stop` from it.
`container-compose` is needed for Compose projects.

The app finds `container` in `/usr/local/bin` (Apple's package), `/opt/homebrew/bin` (Homebrew), on
`PATH`, or at a custom path set in Settings. With more than one copy it uses the one whose container
system is running, else the newest.

## Data flow

```
View → ContainersViewModel → ContainerRuntime → container-apiserver (XPC)
```

- **`ContainerRuntime`**: `Sendable` protocol; two implementations: `ContainerAPIRuntime` (real) and `MockContainerRuntime` (canned data for UI work without a live runtime).
- **`ContainerAPIRuntime`**: calls the apiserver through Apple's `ContainerAPIClient` (pinned to `apple/container` 1.7.1; 1.x clients have worked against 1.0+ runtimes), mirroring what each CLI command does. Library errors are mapped to typed errors (`cliNotFound`, `systemNotRunning`, `notFound`, `requestFailed`).
- **`ContainerSystemCLI`**: runs `container system start`/`stop` via `ProcessRunner` (they register the installed apiserver with launchd). Discovers the binary in order: UserDefaults override → of the copies in `/usr/local/bin`, `/opt/homebrew/bin` and on `PATH`, the one next to the running apiserver, else the newest.
- **`ToolchainInstalling`** / **`SystemToolchainInstaller`**: the setup window's seam: detects the installed tools, downloads and verifies Apple's package and the `container-compose` binary, installs through Homebrew or one administrator prompt, and starts the system. `ToolchainRequirements` holds each release's minimum and recommended versions, download URLs and SHA-256s; `ToolchainPlanner` turns what's installed into steps. Tests use `MockToolchainInstaller`.
- **`ComposeRuntime`** / **`ContainerComposeCLIRuntime`**: separate seam for `container-compose`, with its own binary discovery keyed by `containerComposeCLIPath` in UserDefaults. `down` is absent by design (see CLAUDE.md); stopping uses `ContainerRuntime.stop(id:)` on the project's containers.
- **`ComposeFileParser`**: parses compose YAML with Yams to list services before the first `up`. Lenient: unknown keys are ignored, null service bodies allowed.
- **`ComposeProjectStore`**: persists registered compose-file paths in UserDefaults (`composeProjectPaths`).
- **`ProcessRunner`**: wraps `Foundation.Process`. Reads stdout and stderr concurrently to prevent pipe-buffer deadlocks; sets stdin to `/dev/null` so interactive prompts fail fast.
- **Model mapping** (`ContainerAPIModels.swift`): maps the library's `ManagedContainer`, `ContainerStats` and `ImageResource` to flat UI models (`ContainerSummary`, `ContainerStats`, `ImageSummary`). A container's id doubles as its name.
- **Stats**: the runtime reports cumulative `cpuUsageUsec`; CPU % is derived from the delta between two samples in `ContainersViewModel.mergeStats`.
- **Menu bar menus** (`MenuBarCommands`): act on the selection of the page being shown; the sheets and confirmations they open live on the view model.
- **Widgets**: the sandboxed widget extension can't reach the container system, so the app writes a `WidgetSnapshot` to a shared App Group folder after its live poll and reloads the widgets when a container or the system changes state. Start, Stop and Refresh in a widget queue a request there and post a Darwin notification the app answers. The App Group needs a team signature: ad-hoc builds run, but their widgets stay empty.
- **`TerminalLauncher`**: opens a shell via `osascript → Terminal.app`. Validates the container id against `^[A-Za-z0-9._-]+$` before interpolation (injection defense).

## Verifying the tools it installs

Without Homebrew, the setup window downloads Apple's signed `container` installer package and the
`container-compose` release binary from their GitHub releases. Each download must match the SHA-256
that version of Container pins, and Apple's package must also carry Apple's notarized Developer ID
signature (team `UPBK2H6LZM`). macOS asks for an administrator password once to install them into
`/usr/local`.

## Project layout

```
ContainerApp/
  ContainerAppApp.swift          # app entry point, scenes and menu commands
  Models/                        # flat UI models: containers, images, volumes, networks, prune, logs…
  Runtime/                       # ContainerRuntime + ComposeRuntime and their API, CLI and mock implementations
    Toolchain/                   # installing and updating container and container-compose
  ViewModels/                    # ContainersViewModel (the app's UI state) and the setup window's model
  Intents/                       # Shortcuts actions and the container entity for Spotlight
  Views/
    MenuBar/                     # popover views
    Menus/                       # the menu bar's Container, Image, Compose and System menus
    Dashboard/                   # window views: sidebar, lists, detail panels, sheets, command palette
    Settings/                    # Settings tabs
    Setup/                       # the tools setup window
    About/                       # About Container window
    Shared/                      # badges, banners, empty states, shared editors
  Utilities/                     # TerminalLauncher, Compose parsing and store, file drops, image suggestions
  Resources/                     # app icon, assets, ThirdPartyNotices.txt
ContainerWidgets/                # WidgetKit extension (sandboxed): widgets, timeline providers, intents
Shared/                          # WidgetSnapshot and the App Group folder, compiled into the app and the widgets
ContainerAppTests/               # Swift Testing suites and view snapshots
Fixtures/                        # captured real CLI output (backs model-mapping tests)
project.yml                      # XcodeGen spec: edit this, not the .xcodeproj
```

<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Container app icon">
</p>

<h1 align="center">Container</h1>

<p align="center">
  Mac application UI for <a href="https://github.com/apple/container">Apple's <code>container</code></a>.
</p>

<table align="center">
  <tr>
    <td><img src="docs/images/menu-bar.png" width="270" alt="The menu-bar popover: container system CPU and memory, running containers with their CPU use, stopped containers"></td>
    <td><img src="docs/images/dashboard.png" width="485" alt="The dashboard window: the grouped sidebar with counts and the container system status, the containers list, and the Stats tab of a running container"></td>
  </tr>
</table>

Inspect, control and shell into containers without leaving the menu bar.

The app talks to the installed container system directly through Apple's own Swift client library (`ContainerAPIClient`, the same one the `container` CLI is built on), so containers, images and stats are shared with the CLI and `container-compose`. Apple's `container` package must still be installed: the app runs `container system start`/`stop` from it, and expects the binary at `/usr/local/bin/container` (the official package location), `/opt/homebrew/bin/container`, or a custom path configured in Settings.

## Installation

Add the [Open Southeners Homebrew tap](https://github.com/open-southeners/homebrew-tap), then install Container:

```bash
brew tap open-southeners/tap
brew install --cask open-southeners/tap/container-app
```

## Features

### Menu bar
- Icon with the number of running containers, a CPU sparkline and memory in use
- Container system status, with a CPU graph and memory for all containers
- Running containers with their CPU use, and the stopped ones one click away
- Start or stop the container system, open the dashboard or Settings, quit

### Widgets
- **System** (small): running count, CPU graph and memory, like the menu bar
- **Container** (small): one container of your choice, with Start or Stop
- **Containers** (medium): the running containers with CPU and memory
- **Overview** (large): system, running and stopped containers, Refresh and Open Dashboard
- Tapping a container opens it in the dashboard; widgets update while Container is running

### Dashboard
- Sidebar grouped into Containers (All / Running / Stopped), Resources (Images, Volumes, Networks) and Projects (Compose), with counts and the container system's status
- Containers list with live CPU and memory, and a search field (⌘F) for each page
- Per-container panel with **Overview**, **Environment**, **Logs** and **Stats** tabs, plus **Shell**, **Stop**, **Kill** and **Delete**
- Live logs that follow the output as it's written, with a line filter, pause and the VM's boot log
- Clickable details on the Overview: ports open in the browser, bind mounts in Finder, the image in Images; the ID and addresses copy
- Stats for the last minute: CPU, memory, network and disk I/O
- **Images**: size, whether each image is in use, inspect, delete and prune; pull, tag, push, save, load, and **build** from a Dockerfile with BuildKit's output shown live
- **Volumes**: size, the containers using each one, create, delete and prune
- **Networks**: mode, subnet and the containers attached with their addresses; create, delete and prune
- **Compose**: register compose files, then **Up**, **Build** and stop whole projects or single services (needs `container-compose`)

### Adding Compose projects
A compose file, or the folder that holds one (`compose.yaml`, `compose.yml`, `docker-compose.yaml` or `docker-compose.yml`), can be added from Finder in several ways:
- Drag it onto the dashboard window or Container's Dock icon, or use **Open With → Container**
- Right-click it and choose **Add Compose Project to Container** (under **Quick Actions** or **Services**)
- The **Add Compose Project** Shortcuts action, which can also start the services. To make your own right-click item, create a shortcut that receives files from **Quick Actions** in Finder, add **Add Compose Project** with **Start Services** on, and turn on **Use as Quick Action**

### Building images
**Build Image** on the Images page builds a Dockerfile in the container system's BuildKit builder (started on first use), like `container build`, and shows its output as it runs. A Dockerfile (`Dockerfile`, `Containerfile`, `Dockerfile.<name>` or `<name>.dockerfile`), or the folder that holds one, opens the sheet filled in from Finder too:
- Drag it onto the dashboard window or Container's Dock icon, or use **Open With → Container**
- Right-click it and choose **Build Image with Container** (under **Quick Actions** or **Services**)
- The **Build Image** Shortcuts action builds it under the name you give and returns the image's name

A plain `Dockerfile` has no file type macOS knows, so Container is offered for any file in **Open With** and the right-click menu (never as the default app) and turns away anything that isn't a Dockerfile.

### Settings (⌘,)
- **General**: custom CLI paths, Docker aliases and About; **System**: `config.toml`; **Storage**: disk usage and pruning; **DNS**: local domains
- Container system defaults from `config.toml`: CPUs and memory for containers, the builder and `container machine`, Rosetta, DNS and network; saved changes offer a restart so they apply
- Optional `docker` / `docker compose` shell functions that forward to the container CLIs
- Custom paths for the `container` and `container-compose` binaries
- **Disk usage** of images, containers and volumes, with how much pruning would free
- **Local DNS domains**: add or delete them (asks for an administrator password) and choose the default
- **Prune Everything**: stopped containers, unused volumes and networks, and dangling images in one sheet, with the space each frees
- **About Container** shows the version of every part of the container system, with **Copy Versions** for bug reports

## Building

The Xcode project is generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is gitignored. Regenerate it before opening in Xcode or after changing `project.yml`.

```bash
# Install XcodeGen if needed
brew install xcodegen

# Generate the project and build
xcodegen generate
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' build
```

### Demo mode

Debug builds started with `CONTAINER_APP_DEMO=1` show canned containers, images and live-looking stats instead of the real container system, for screenshots and UI work:

```bash
open --env CONTAINER_APP_DEMO=1 path/to/Debug/Container.app
```

### Running tests

```bash
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' test
```

The test suite includes:

- **Unit tests** — model-mapping tests against real CLI fixture output (`Fixtures/`), error classification, log reading, DNS domains, disk usage, stats merge logic, and `TerminalLauncher` shell-command generation. Always run.
- **Integration tests** (`ContainerAPIRuntimeIntegrationTests`) — skipped automatically when the CLI is absent or the system is stopped; creates and cleans up scratch containers when it runs.

Run a single suite:

```bash
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' \
  test -only-testing:ContainerAppTests/ContainerAPIModelsTests
```

## Distribution

App Sandbox is **disabled** — the app must reach the container system's XPC apiserver and spawn the CLI to start and stop it. Distribution is via **Developer ID**, not the Mac App Store. Opening a shell in a container triggers a one-time macOS Automation consent prompt (declared via `NSAppleEventsUsageDescription`).

Release builds (tags) are signed with a Developer ID Application certificate under the hardened runtime, notarized and stapled by `scripts/sign-and-notarize.sh`. Branch and pull request builds stay ad-hoc signed. The release workflow uses the same Apple secrets as the organization's other macOS apps:

| Secret | What it holds |
| --- | --- |
| `APPLE_CERTIFICATE` | The Developer ID Application certificate and its private key, exported from Keychain Access as `.p12`, then `base64 -i cert.p12` |
| `APPLE_CERTIFICATE_PASSWORD` | The password set when exporting the `.p12` |
| `APPLE_ID` | The Apple Account of the developer team, used to notarize |
| `APPLE_PASSWORD` | An app-specific password for that account (account.apple.com → Sign-In and Security) |
| `APPLE_TEAM_ID` | The team ID, e.g. `6ZKL3ZKFLP` |
| `SPARKLE_PRIVATE_KEY` | Sparkle's EdDSA private key, as `generate_keys -x <file>` exports it; signs each release's update |
| `HOMEBREW_TAP_TOKEN` | Optional. A fine-grained token for `open-southeners/homebrew-tap` with Contents read and write; lets a release start the tap's cask update at once instead of at its next scheduled run |

### Updates

The app updates itself with [Sparkle](https://sparkle-project.org). Each release publishes an `appcast.xml` next to its zip, listing that version with its release notes (from CHANGELOG.md) and the zip's EdDSA signature; the app reads the latest release's copy and installs only downloads that match the public key in `SPARKLE_PUBLIC_ED_KEY` (`project.yml`). Debug builds and builds without that key don't update themselves.

The key pair is made once with Sparkle's `generate_keys` (in `SourcePackages/artifacts/sparkle/Sparkle/bin/` after a build): it keeps the private key in your login keychain and prints the public key. Export the private key with `generate_keys -x <file>` into the `SPARKLE_PRIVATE_KEY` secret, then delete the file. Losing the private key means existing installs can't verify later updates, so keep the keychain item backed up.

To check them without releasing, run the **Build** workflow by hand with the current version; the signed zip is kept as the run's artifact. Locally, `SKIP_NOTARIZE=1 scripts/sign-and-notarize.sh path/to/Container.app out.zip` signs with your keychain's Developer ID certificate, and `NOTARY_PROFILE=<profile>` (from `xcrun notarytool store-credentials`) notarizes too.

## Architecture

```
View → ContainersViewModel → ContainerRuntime → container-apiserver (XPC)
```

- **`ContainerRuntime`** — `Sendable` protocol; two implementations: `ContainerAPIRuntime` (real) and `MockContainerRuntime` (canned data for UI work without a live runtime).
- **`ContainerAPIRuntime`** — calls the apiserver through Apple's `ContainerAPIClient` (pinned to `apple/container` 1.7.1; 1.x clients have worked against 1.0+ runtimes), mirroring what each CLI command does. Library errors are mapped to typed errors (`cliNotFound`, `systemNotRunning`, `notFound`, `requestFailed`).
- **`ContainerSystemCLI`** — runs `container system start`/`stop` via `ProcessRunner` (they register the installed apiserver with launchd). Discovers the binary in order: UserDefaults override → `/usr/local/bin` → `/opt/homebrew/bin` → `which`.
- **`ComposeRuntime`** / **`ContainerComposeCLIRuntime`** — separate seam for `container-compose`. Own binary discovery chain keyed by `containerComposeCLIPath` in UserDefaults. `down` is absent by design (see CLAUDE.md); stop/teardown uses `ContainerRuntime.stop(id:)` on matched containers.
- **`ComposeFileParser`** — parses compose YAML with Yams (the app's first SwiftPM dependency) to get accurate service lists before first `up`. Lenient: unknown keys ignored, null service bodies allowed.
- **`ComposeProjectStore`** — persists registered compose-file paths in UserDefaults (`composeProjectPaths`).
- **`ProcessRunner`** — wraps `Foundation.Process`. Reads stdout and stderr concurrently to prevent pipe-buffer deadlocks; sets stdin to `/dev/null` so interactive prompts fail fast.
- **Model mapping** (`ContainerAPIModels.swift`) — maps the library's `ManagedContainer`, `ContainerStats` and `ImageResource` to flat UI models (`ContainerSummary`, `ContainerStats`, `ImageSummary`). Container id doubles as name.
- **Stats** — the runtime reports cumulative `cpuUsageUsec`; CPU % is derived from the delta between two samples in `ContainersViewModel.mergeStats`.
- **Widgets** — the sandboxed widget extension can't reach the container system, so the app writes a `WidgetSnapshot` to a shared App Group folder after its live poll and reloads the widgets when a container or the system changes state. Start, Stop and Refresh in a widget queue a request there and post a Darwin notification the app answers. The App Group needs a team signature: ad-hoc builds run, but their widgets stay empty.
- **`TerminalLauncher`** — opens a shell via `osascript → Terminal.app`. Validates the container id against `^[A-Za-z0-9._-]+$` before interpolation (injection defense).

## Project layout

```
ContainerApp/
  ContainerAppApp.swift          # app entry point, scene declarations
  Models/                        # ContainerSummary, ContainerState, ContainerStats, …
  Runtime/                       # ContainerRuntime + ComposeRuntime protocols + API/CLI/mock implementations
  ViewModels/ContainersViewModel.swift
  Intents/                       # Shortcuts actions (Add Compose Project, Build Image)
  Views/
    MenuBar/                     # popover views
    Dashboard/                   # window views (sidebar, table, detail panel, tabs, images, compose, settings)
    About/                       # About Container window
    Shared/                      # ErrorBannerView, EmptyStateView, state colours
  Utilities/                     # TerminalLauncher, ComposeFileParser, ComposeProjectStore, FileDropResolver, FileReceiver
ContainerWidgets/                # WidgetKit extension (sandboxed): widgets, timeline providers, intents
Shared/                          # WidgetSnapshot and the App Group folder, compiled into the app and the widgets
ContainerAppTests/               # Swift Testing suites
Fixtures/                        # captured real CLI output (backs model-mapping tests)
project.yml                      # XcodeGen spec — edit this, not the .xcodeproj
```

## Contributing

Bug reports, feature requests and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers setup, the issue forms and labels, and the pull request checklist; questions go to [Discussions](https://github.com/open-southeners/ContainerApp/discussions). Report security vulnerabilities privately, as [SECURITY.md](SECURITY.md) says.

## License

Container is released under the [MIT License](LICENSE).

Container is an independent, standalone UI application and is **not affiliated with or endorsed by Apple**. The built app links Apple's [`container`](https://github.com/apple/container) client libraries and [`containerization`](https://github.com/apple/containerization), both licensed under the [Apache License 2.0](https://github.com/apple/container/blob/main/LICENSE), together with their open-source dependencies (SwiftNIO, gRPC Swift, SwiftProtobuf and others, under their own licenses). Their license texts and NOTICE files ship inside the app as `ThirdPartyNotices.txt` (Settings → **Open Source Licenses**, or **Acknowledgments** in About Container), generated by `scripts/generate-third-party-notices.py`. The `container` runtime itself is not bundled: the app talks to the separately installed `container-apiserver` and runs the separately installed `container` CLI.

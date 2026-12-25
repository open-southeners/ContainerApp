# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- The System page's log hides the red `xpc client handler connection error [error=Connection invalid]` lines, which the container services log when a client disconnects, usually after its request was answered. They no longer push other entries out of longer periods such as **Last day**. Tick **Closed connections** to see them.

## [1.12.0] - 2026-12-18

### Added

- **Menu bar readout options**: Settings → General → **Menu Bar** chooses what shows beside Container's icon in the menu bar: the running container count, the CPU graph, the memory in use and the disk space in use, each on or off. **Icon only** hides the readout and keeps the icon alone, without forgetting which parts you picked. The popover still shows every number.

### Changed

- Container uses much less CPU in the background. With only the menu bar readout on screen it now updates every 10 seconds instead of every 2, and goes back to every 2 seconds as soon as the popover, the dashboard or any other window is showing. The graphs keep their time scale: an update that covers 10 seconds fills five columns with its average. A container that stops on its own or a pinned container that changes is noticed within 10 seconds when no window is open.
- The Images page no longer rereads every image from the container system on each refresh, and each update reads the container list once instead of twice. A platform added to an image you already have from outside Container (a terminal, say) can take up to 30 seconds to show in its size and architectures.

## [1.11.0] - 2026-12-12

### Added

- **Menus for every page**: the menu bar gains Container, Image, Compose and System menus that act on what's selected on the current page (start, stop, open a shell, show logs, pin; run, tag, push, save, rebuild; Compose up, build, pull, down; start or stop the system and the builder, and every prune). File has Run Container, Pull, Build and Load Images, New Volume, New Network and Add Compose Project (⌘O); Edit ▸ Delete deletes the selection, asking first except for containers; View has Refresh and the container panel's tabs (⌥⌘1–4).
- **Registry sign-in**, like `container registry login|logout|list`: Settings → **Network** lists the registries this Mac is signed in to and signs in to new ones, with one-click hosts for Docker Hub, GitHub, GitLab and Quay. Container checks the username and password or access token with the registry before saving it, says plainly when the registry turns it down (with which token GitHub, GitLab or Docker Hub expects), and lets you update or sign out of a login. Logins are the same Keychain items the `container` command uses, so pulls, pushes and runs of private images work with logins made in either place. The first time the container system uses a login, macOS may ask to let `container-core-images` use it: choose **Always Allow**. A login made with the `container` command can only be changed or removed by it, and Container says which command to run.
- When pulling, pushing or running an image fails because the registry wants a login, the error now says to sign in under Settings → Network.
- **Image update checks**: every few hours, Container asks the registry of each pulled image whether its tag now points at a newer image, and marks those images in Images with **Pull Update**. It only reads the tag's digest, which registries (Docker Hub included) don't count as a pull. Images you built or loaded aren't checked. **Check for Updates** on the Images page asks at any time, and Settings → General → **Image Updates** turns the background checks off. Private registries are checked with your saved registry login; a login saved by the `container` command is only used when you click Check for Updates, so macOS can ask first.
- **Recreate with the latest image**: containers made from an older image than the newest one for their tag are marked, **Newer Image** when it's already pulled and **Update Available** when the registry has it. **Recreate** (in the container's panel or its right-click menu) pulls the image if you want, then replaces the container with one made from the same settings (command, environment, ports, volumes, networks, resources and labels) under the same name, and starts it again if it was running. If the new container can't be created, the old one is put back.
- **Command palette**: ⌘K (or Go → Command Palette…) opens a search box that reaches every page and app action, and each container, image and Compose project with what you can do to it: start, stop, open a shell, show logs or stats, pin, recreate, run an image, rebuild, bring a project up or stop it. ↑ ↓ pick, Return runs. A new **Go** menu also gives each page a shortcut, ⌘1 (All Containers) to ⌘8 (System), and ⌥⌘1–⌥⌘4 open the container panel's Overview, Environment, Logs and Stats.
- **Shortcuts actions for containers**: **Start Container**, **Stop Container** and **Open Container**, with the container picked from a list or by name, ready to use in Shortcuts, Siri and Spotlight. Containers are also searchable in Spotlight by name and image; choosing one opens it in the dashboard.
- **Pinned containers**: pin a container from its panel (the pin beside its name) or its right-click menu to list it first in the menu bar, in a card of its own. When a pinned container starts or stops without Container doing it (from a terminal, a crash, `container-compose`), you get a notification; Settings → General → **Notify when a pinned container starts or stops outside Container** turns that off. Pins are kept by name, so a container deleted and made again under the same name stays pinned.
- **Rebuild**: images built in Container remember how they were built, so **Rebuild** (in the image's panel and right-click menu, and the command palette) runs the same build again in one click, with its output in the Build Image sheet. **Edit Build…** opens the sheet filled in as last time to change something first. When the build folder, Dockerfile or a secret file has moved, Container says which instead of building.
- **More run options**: the Run Container sheet has an **Advanced options** section for creating a container without starting it (like `container create`; the button then says **Create**), environment files (`--env-file`), network aliases, tmpfs mounts (`--tmpfs`), the size of `/dev/shm` (`--shm-size`), DNS servers, search domains, options and domain, or no DNS at all (`--no-dns`), capabilities to add or drop, resource limits (`--ulimit`) and kernel boot arguments (`--kernel-arg`). They're checked as you type and appear in the copyable `container` command.
- **System page**: a new **System** page in the sidebar shows the container services' version and build, where the installation and its data live (with Show in Finder), the default kernel's version, file and boot arguments, and the running system's properties as `container system property list` prints them, with Copy. Its **Logs** tab shows the container services' own log, like `container system logs`, for the last 5 minutes, hour or day, with errors in red, an **Errors only** switch and a filter; it works while the system is stopped too.
- **Notifications for finished tasks**: when a prune, pull, push, save, load, build or recreate finishes while you're in another app, Container posts a macOS notification with the result (such as "Deleted 56 images and freed 9.16 GB") instead of leaving it in the page's banner; clicking it opens the page or container it's about. While Container is in front, results still show in the banner. macOS asks for permission the first time one of these tasks starts; without it, or with Settings → General → **Notify when a long task finishes in the background** turned off, results stay in the banner. Errors always stay in the window.
- **Prune other platforms**: the image prunes (Dangling Images…, All Unused Images…) and Settings → Storage → Prune Everything now also list, per image, the unpacked copies of platforms this Mac doesn't run, such as `linux/amd64` or `linux/s390x` copies left by earlier multi-platform pulls, with the space each takes, and remove them while keeping the image. Platforms a container runs are left alone, and a removed platform is unpacked again if you ever run it. The downloaded layers of those platforms stay until the image is deleted. When a prune lists more than one kind of item, each kind gets a checkbox to keep it.
- **Image suggestions while typing**: the Image field in Run Container and Pull Image suggests images on this Mac that match, then Docker Hub repositories (official images first, with their descriptions), and once you type `:` after a name, that repository's tags, newest first. Choosing one in Run Container also names the container after it, as picking from the menu does. What you type is sent to Docker Hub's public search after a short pause; references to other registries (`ghcr.io/…`, `localhost:5000/…`) are only matched against images on this Mac.

### Changed

- The **volume and network details** panels now look like the image and container panels: In Use and Built-in badges in the header, and details in grouped sections. Click a value to copy it (name, subnet, gateway), show a volume's disk image in Finder, or jump to a container that uses it.
- **Add Project** on the Compose page is now a **+** button in the toolbar, like New Volume and New Network on their pages, instead of a button under the project list.
- **Pulls fetch only this Mac's platform.** Pull, Pull Update and Recreate now download and unpack just the `linux/arm64` version of an image (or the container's own platform), like Docker, instead of every platform it's published for: a multi-platform image such as `redis` took around 900 MB unpacked for eight platforms, of which this Mac runs one. An image published only for another platform (amd64-only, say) is fetched for that one, and `CONTAINER_DEFAULT_PLATFORM` still picks the platform when set. Push and Save send every platform that's on this Mac. Images pulled before keep their other platforms until you prune them (below) or delete and pull the image again.
- The **About** window is quieter: component versions are in smaller grey type without colons, and the line about the linked client and the copyright notice are gone.
- The image panel's header no longer repeats the tag as a badge: it's already in the reference under the name.
- Settings has one **Network** tab instead of DNS and Registries: local DNS domains, the container network's IPv4 and IPv6 subnets, and the default registry with your registry logins. Settings → System now covers only resources, the builder, machines and the configuration file.
- Detail panels with several status badges (a container's state and a newer image, a network that's built in and in use) show them as small overlapping icons that fan out into labels when you point at them, so the header keeps its room for the name and buttons.

### Fixed

- **Widgets no longer go blank after an update.** The previous version's widget process kept running after Container updated, and macOS threw away everything it drew, leaving grey placeholders (and the large widget stuck on the old layout) until the Mac restarted. Container now ends that leftover process when it starts, so the widgets come back on their own. If yours are blank now, updating to this version and opening Container fixes them.

## [1.10.0] - 2026-12-09

### Added

- **Run containers**, like `container run -d`: **Run Container** in the toolbar (⇧⌘N), or **Run** on an image's panel and right-click menu, opens a sheet that creates a container from an image and starts it, pulling the image first when it isn't on this Mac. Set its name, platform (including amd64 images under Rosetta), command, entrypoint, working directory and user; publish ports (`8080` → `80`, `/udp`, or `127.0.0.1:` to keep a port local); mount folders from this Mac or volumes (created if they don't exist, `:ro` for read-only); add environment variables and labels; pick a network; give it its own CPUs and memory instead of the system's defaults; and turn on `--rm`, `--init`, `--read-only`, `--rosetta`, `--ssh` or `--virtualization`. The sheet shows the equivalent `container run` command to copy, and the image download's progress while it starts; the new container is selected once it runs.
- **Builder management**, like `container builder status|start|stop|delete`: Settings → System → **Image Builder** shows whether the builder container is running, with its CPUs, memory and address, and lets you start it ahead of a build, stop it to free its CPUs and memory, or delete it (with its build cache). When the builder runs with older settings than the container system's, it says so and offers **Restart** to recreate it with the current ones. The Build Image sheet's **Builder** row also shows whether it's running.

### Changed

- **CPU and memory are measured against this Mac**: the menu bar's CPU graph, the popover and the widgets show the running containers' CPU as a share of the Mac's cores, and their memory as a share of its RAM, instead of a share of what the containers were given. The memory bar also shows, paler, what the containers' memory limits add up to (capped at the Mac's memory, which they can exceed); hover over the CPU figure or the memory bar in the popover for the numbers.
- The **disk bar** in the menu bar popover and the medium and large widgets now fills to the space used on the whole drive, with the container system's share of it in full colour at the start; hover over it in the popover to see both sizes and the drive's capacity.

### Fixed

- The containers table's **CPU** and **Memory** columns no longer go blank while the dashboard refreshes (after starting or stopping a container, or every few seconds): running containers keep their last figures until new ones arrive.
- The **Containers** (large) and **Running Containers** (medium) widgets no longer cut off their top and bottom since the disk rows were added: the large widget lists as many containers as fit, and the medium widget's CPU graph gives up a row when it needs the room.

## [1.9.0] - 2026-12-08

### Added

- **Disk usage** in the menu bar, its popover and the widgets: the space the container system's images, containers and volumes take (what `container system df` totals), shown below memory. The menu bar item stacks RAM over disk, and the popover and the medium and large widgets add a bar for its share of the drive. It's reread once a minute.
- **Drag and drop Compose projects**: drop a compose file, or the folder that holds one, on Container's Dock icon or anywhere on the dashboard window to add it as a project; the Compose page opens with it selected. **Open With → Container** in Finder does the same, and Container never becomes the default app for YAML files or folders. Any YAML file with `services:` counts, whatever its name; a folder is searched for `compose.yaml`, `compose.yml`, `docker-compose.yaml` or `docker-compose.yml`, in that order. Several can be dropped at once, a project that's already added is just selected, and anything else gets a short notice saying why it wasn't added.
- **Add from Finder's right-click menu**: **Add Compose Project to Container**, under **Quick Actions** or **Services** when you right-click a compose file or the folder that holds it, adds it as a project.
- **Add Compose Project** Shortcuts action: adds compose files or folders as projects and, with **Start Services** on, runs their services. Make a shortcut with it and turn on **Use as Quick Action** for a right-click item that adds and starts a project in one go.
- **Build images** from a Dockerfile, like `container build`: **Build Image** on the Images page lays the build out in sections. **Source** takes the build folder and the Dockerfile (or uses the folder's `Dockerfile` or `Containerfile`) and shows the base images and stages it reads from it. **Image** sets the name, any other names to tag it with, the platforms (`linux/arm64`, `linux/amd64` or both) and a target stage picked from the Dockerfile's named stages. **Build arguments**, **Labels** and **Secrets** are lists you edit with + and −; build arguments offer the Dockerfile's `ARG`s with their defaults, and a secret is a file mounted with `RUN --mount=type=secret` that never ends up in the image. **Options** pull newer base images (`--pull`), skip cached layers (`--no-cache`) or forward your SSH agent (`--ssh default`). The sheet then shows BuildKit's output as it runs, and the new image is selected on the Images page when it's done. Hide the sheet and the build keeps going, with a banner on the Images page to bring its output back; **Stop Build** cancels it. The builder container starts on first use, with the container system's DNS and build settings.
- **Build from Finder**: drop a Dockerfile (`Dockerfile`, `Containerfile`, `Dockerfile.<name>` or `<name>.dockerfile`), or a folder holding one, on the dashboard window or the Dock icon, or right-click it and choose **Build Image with Container**, to open the Build Image sheet filled in: the Dockerfile's folder as the build context and a name from the folder (`Dockerfile.dev` in `web/` suggests `web:dev`). Compose files dropped alongside are still added as projects. Because a plain `Dockerfile` has no file type of its own, Container is offered in **Open With** and the right-click menu for any file, and turns away files that aren't Dockerfiles with a notice.
- **Build Image** Shortcuts action: builds a Dockerfile, or a folder holding one, under the name you give (or one from the folder) and returns the image's name. Container shows the build's output while it runs.
- **Container setup**: when Apple's `container` or `container-compose` is missing, Container opens a setup window that installs them and starts the container system, so the app works straight from the GitHub download. With Homebrew it runs `brew install container container-compose`, as the cask does; without it, it downloads Apple's signed `container` package and the `container-compose` release from GitHub, installs only files that match the checksums this release of Container expects (and, for Apple's package, carry Apple's notarized signature), and asks for an administrator password once. A first start installs the recommended Linux kernel. Open it any time from **Container Tools…** in the app menu, Settings → General → **Container Tools** or the About window.
- **Tool updates**: after Container itself updates, it offers to bring `container` and `container-compose` up to the versions that release is built for, through Homebrew or Apple's package, whichever installed them. Nothing updates without asking, and updating `container` lists the running containers and waits for your OK before stopping the container system (they aren't started again). Tools installed some other way are left alone, with a note on what to update.

### Fixed

- On a Mac with both Apple's `container` package and Homebrew's `container`, Container now uses the copy whose container system is running (or the newest when it's stopped), instead of always the one in `/usr/local`. Before, an old package could start an old runtime and show the wrong CLI version in About.

## [1.8.0] - 2026-12-07

### Added

- **Automatic updates**: Container checks for new versions and offers to install them, with the release notes, from **Check for Updates…** in the app menu or on its own once a day. Settings → General → **Updates** turns automatic checks off and shows when it last looked. Every download is verified against the project's signing key before it's installed. Versions before this one still update through Homebrew or a manual download.
- **Stop notifications**: turn on Settings → General → **Notify when a container stops unexpectedly** to get a notification when a running container stops and Container didn't stop it, with its last log lines, a **Show Logs** button that opens them in the dashboard, and **Start** to bring it back. Three or more stopping at once arrive as one notification, a container that keeps dying is reported at most every five minutes, and the container system stopping with containers running is reported once. The runtime doesn't record why a container stopped, so stops made from a terminal (`container stop`, `container-compose down`) are reported too. Off by default.

### Changed

- **Docker aliases**: `docker compose stop` (and `docker-compose stop`) now works, stopping the project's containers through `container-compose down`, which only stops them in `container-compose` 1.3.0. The other new 1.3.0 commands (`pull`, `ps`, `images`) already passed straight through. Settings → General now notices aliases installed by an older version and offers **Update Docker aliases**, which replaces them where they are in your shell's rc file.
- CPU graphs in the menu bar, its popover and the widgets now scale to recent load (10, 25, 50 or 100%, picked from the peak) instead of a fixed 0–100%, so light load is visible in the grids and no longer fills the menu bar line. The menu bar line and the popover grid share one scale and cover the same ~1.5 minutes, so they show the same picture.
- The popover's top card, and the large widget's, is headed **CPU** with the current percentage while the system runs, instead of "Container system · Running" over a separate "CPU, all containers" row.

### Fixed

- After the container system was stopped and started again while Container stayed open, the app showed no containers and the menu bar kept switching between "0 running" and the plain icon until it was relaunched. It now reconnects on its own.
- Removing the Docker aliases no longer joins the lines just before and after them in your shell's rc file when they weren't at the end of it.

## [1.7.0] - 2026-12-06

### Added

- **Compose profiles**: a **Profiles** menu on a Compose project turns the compose file's profiles on and off (remembered per project). Services with profiles show them as tags and start only when one of their profiles is on; starting such a service on its own turns its profiles on for that command. Needs `container-compose` 1.3.0.
- **Pull** for Compose projects and single services fetches their images without starting anything (`container-compose pull`, 1.3.0).
- **Pull Image** on the Images page downloads an image by name (`nginx:latest`, `ghcr.io/owner/app:1.0`), with a progress bar while it fetches and unpacks.
- **Tag**, **Push** and **Save** for an image, from its context menu or detail panel: give it another name, upload it to its registry (signing in with the credentials `container registry login` stored), or write it to a `.tar` archive. **Load Images** in the toolbar brings images back from such an archive.
- **Prune Images** now offers **All Unused Images** besides dangling ones: every image no container uses, tagged or not, as `container image prune --all` does. The sheet lists each one with its size first.

### Fixed

- Stopping one Compose service now also stops every service that depends on it through others, not only the ones that depend on it directly: with `web → api → db`, stopping `db` stops `web` and `api` first.

## [1.6.0] - 2026-12-04

### Added

- **Volumes** page: every volume with its size on disk, the containers that mount it and when it was created. Create a volume with **New Volume**, delete one nothing uses, show its disk image in Finder, jump to the containers that use it, and **Prune Volumes** to remove the ones no container mounts.
- **Networks** page: every network with its mode (NAT or host only), subnet, gateway and the containers attached to it, with their addresses while they run. Create a network with **New Network** (name, mode and an optional subnet), delete one nothing uses, and **Prune Networks** to remove the unused ones. The built-in `default` network can't be deleted.
- **Live logs**: the Logs tab follows the container's output as it's written, keeping the newest line in view unless you scroll up. **Filter lines** narrows it to matching lines, **Pause** stops following, **Copy** copies what's shown, and **Boot** switches to the virtual machine's boot log.
- **Disk usage** in Settings → Storage: how much space images, containers and volumes take, how much of it pruning would free, and where the container system keeps its data.
- **Local DNS domains** in Settings → DNS: list, add and delete the domains this Mac resolves container names under (as `container system dns` does; macOS asks for an administrator password), and pick the default domain new containers get a name in.
- **Widgets** for the desktop and Notification Centre, in the menu bar's style: **System** (small) shows how many containers run with a CPU graph and memory; **Container** (small) follows one container you pick, with a button to start or stop it; **Containers** (medium) lists the running ones with their CPU and memory; **Overview** (large) adds the stopped ones, a Refresh button and a way to open the dashboard. Tapping a container opens it in the dashboard. Widgets show what Container last saw, so Container needs to be running to keep them current.
- **Prune Everything** in Settings → Storage: one sheet lists stopped containers, unused volumes and networks, and dangling images with the space each frees, including volumes and networks that only the stopped containers being deleted use. Uncheck a group to keep it.

### Changed

- **Refined sidebar**: pages are grouped under Containers, Resources (Images, Volumes, Networks) and Projects, each with a count, and the container system's status sits at the bottom with a button to start or stop it (replacing the toolbar's Start and Stop buttons).
- **Settings has its own window**, opened with Container → Settings… (⌘,), from the menu bar, or from the Compose page's Open Settings, instead of being a page in the dashboard. It's split into **General**, **System**, **Storage** and **DNS** tabs.
- **Prune shows the space you'll get back** before you confirm: the sheet lists every stopped container with the disk space it takes and every dangling image with its size, plus the total. Only the containers listed are deleted, and afterwards a banner says what was deleted and how much space was freed.

## [1.5.1] - 2026-12-03

### Changed

- Releases are **signed with Developer ID and notarized by Apple**, so Container opens straight away instead of being blocked by Gatekeeper on first launch.

## [1.5.0] - 2026-12-03

### Added

- **Search** in the dashboard toolbar filters the current page: containers by name or image, images by name or tag, and Compose projects by name. Each page keeps its own search, and **Edit → Find** (⌘F) jumps to the field.
- **Clickable container details** on the Overview: a published TCP port opens in your browser at its address on this Mac (`localhost` when it listens on every address), a bind mount's folder opens in Finder, the image jumps to it in Images, and the ID, IP addresses, gateway and MAC address copy to the clipboard (addresses without their `/24`-style prefix). An icon beside each value shows what a click does.
- **About Container** window, from the app menu or Settings: the app's version plus the version of each part of the container system it works with — the container services, the `container` CLI, containerization, the Linux kernel, the image builder and `container-compose` — and the container client built into the app. Parts that can't be read show as "Not running" or "Not installed". **Copy Versions** copies them all as text for bug reports, and there are links to the release notes, acknowledgments and GitHub.
- **Container System settings** in Settings: the container system's own defaults from its `config.toml`. CPUs and memory for new containers, the image builder and `container machine` can be set with sliders up to this Mac's cores and memory. Rosetta for builds, nested virtualization and the machines' home-folder access are switches. The DNS, registry and network defaults are shown. Changes are saved to `~/.config/container/config.toml`, keeping the rest of the file, and a prompt offers to restart the container system so they apply.

### Changed

- **The app is now called Container** (`Container.app`) instead of ContainerApp. Settings carry over. If you installed it by hand, delete the old `ContainerApp.app` from Applications after installing; Homebrew replaces it for you.
- New dark **app icon**: the same box on a black background instead of lime green.
- **Container Overview** now shows everything `container inspect` reports, in sections: image digest and platform, process (command, working directory, user), resources, each network's addresses, DNS and ports, mounts, labels and runtime options. It replaces the Inspect tab; **Copy JSON** on the Overview still copies the raw inspect JSON.
- New **Environment** view lists a container's environment variables in a sortable Name/Value table, with a Copy button for `NAME=value` lines.
- **Stats** view redesigned as two cards. **CPU & Memory** has rings with a dotted graph of the last minute for each, plus the process count. **Network & Disk I/O** shows network in and out, and disk read and write, each as a rate over a dotted graph of the last minute, with totals underneath. CPU is shown as a share of the container's allocated cores.
- **Menu bar** redesigned: the menu bar item shows the running container count, a CPU sparkline and the memory in use, and the popover is now stacked cards — the container system with combined CPU and memory, running containers with live CPU bars (logs, shell and stop appear on hover), stopped containers in a collapsible list, and a dock for refresh, start/stop system, dashboard, settings and quit.
- **Image details** now use the same layout as containers. Header buttons switch between **Overview** and **Environment**, and **Delete** sits beside them. The Overview shows what `container image inspect` reports, in sections: digest, size and the containers using the image; each platform with its size and digest; and the entrypoint, command, working directory, user and layer count, plus labels. It replaces the Raw JSON tab; **Copy JSON** copies the same JSON. Environment lists the image's default environment variables.
- The container detail panel's tabs are now buttons in its header (Overview, Environment, Logs, Stats), next to the Shell, Start/Stop, Kill and Delete actions; they shrink to icons with tooltips when the window is narrow.
- Built against `container` 1.7.1 (was 1.5.0), which brings the image-pull digest check and other fixes from the newer client library. The app still works with `container` 1.0 and later.

### Fixed

- Nodes of a `container cluster` no longer show up as containers, so they can't be stopped or deleted from the app by mistake, the same way the `container` CLI hides them.
- Clicking a column header in the Containers, Images and Compose tables now sorts by that column; click it again to reverse the order. CPU, Memory and Size sort by value, and the Compose Status and Services columns sort by how many services are running.

## [1.4.0] - 2026-10-18

### Added

- Docker-compatibility shell-function layer translating Docker commands (`docker ps`, `docker images`, etc.) to Apple `container` and `container-compose` CLIs, available as a standalone `scripts/docker-compat.sh` script and installable from Settings.
- "Docker compatibility" section in Settings with Install/Remove buttons that reversibly write shell-function blocks into the user's login-shell rc file (`~/.zshrc` or `~/.bash_profile`).
- **Open Source Licenses** in Settings → About, opening the bundled licenses and NOTICE texts of the open-source software included in the app.

### Changed

- **Native container system client**: the app now talks to the container system directly through Apple's `ContainerAPIClient` Swift library instead of running the `container` CLI and parsing its output, so listing, stats, logs, inspect, start, stop, kill, delete, prune and image actions no longer spawn a process. It works with `container` 1.0 and later; the `container` CLI is still required, and still used, for Start System and Stop System.
- Failed container and image actions now show the container system's own explanation (`Container system request failed: …`) instead of a CLI exit code.

## [1.3.0] - 2026-06-13

### Added

- Compose projects section for registering Docker Compose files, persisting them across launches, viewing per-service state, and running project or service Up, Down, and Build actions.
- Compose project detail panel with service images, container states, action output, and a shortcut to open matching containers in the main dashboard.
- `container-compose` runtime integration with independent binary discovery, a configurable path in Settings, an installation prompt when unavailable, and mock runtime support.
- Compose YAML parsing via Yams, including declaration-order preservation, null service bodies, `depends_on` array and map forms, explicit `container_name` values, and dependency-aware project stop ordering.
- Duplicate Compose project-name detection with an explanatory warning for container identifier collisions.
- Live Compose command output while images are pulled or built, with ANSI and carriage-return progress formatting cleaned for display.
- Homebrew installation instructions for the Open Southeners tap and `container-app` cask.
- Compose parser, project store, status matching, action error, duplicate-name, runtime, and live-progress test coverage.

### Fixed

- Compose services now match containers using explicit `container_name` values when present, fixing projects that remained at `0 of N running` despite their containers running.
- Compose Down actions now stop containers using their resolved custom names and project dependency order.
- Compose action failures remain visible after refresh and include useful command output instead of being hidden by macOS system logging noise.
- Compose progress output is shown before the command finishes instead of appearing only after long image downloads or builds complete.
- Compose services retain their YAML declaration order, and `depends_on` values are parsed without rejecting mixed map value types.
- Container lists, image state, and Compose status refresh correctly after actions; stale image state is cleared when the container system is unavailable.
- Logs use the native selectable monospaced text view, preventing long output from disappearing at Core Animation texture limits.
- Integration tests discover the Apple `container` binary through standard paths and `which` instead of assuming `/usr/local/bin/container`.

### Changed

- `ProcessRunner` now supports working directories and incremental stdout/stderr callbacks while retaining complete buffered command results.
- Binary discovery caching is shared through `BinaryCache`, and Compose actions use a common asynchronous action scaffold for busy state, refresh ordering, output, and error handling.
- Settings path override controls are shared between the Apple `container` and `container-compose` CLIs.
- Compose Down uses the Apple `container stop` command because `container-compose down` 0.12.0 is incompatible with Apple container runtime 1.0.0.

## [1.2.0] - 2026-06-12

### Changed

- Project renamed from ContainerBar to ContainerApp: source directories, Xcode targets, scheme, bundle identifiers, and all documentation updated accordingly.

## [1.1.0] - 2026-06-11

### Added

- Images section in the dashboard sidebar: sortable table with Name, Architecture, Size, and In-Use columns; per-image detail panel with raw JSON inspect; individual delete and Prune Images (dangling only) actions. Size is summed across `variants[]` — manifest descriptor size is excluded.
- In-use detection for images: cross-references running containers' `imageReference` field against the fully-qualified image name.
- `Start` container action added to the detail panel header, menu bar row, and context menu — shown in place of Stop for stopped containers; Kill and Shell remain disabled when the container is not running.
- Right-click context menu on container table rows. Single-row: Logs, Shell (disabled when stopped), Inspect, divider, Start/Stop (state-dependent), Kill (disabled when stopped), Delete. Multi-row: Kill Selected (disabled when none are running), Delete Selected.
- Automatic log polling in the Logs detail tab: loads on tab activation and refreshes every 2 s in quiet mode (no loading indicator). Cancels and clears when the selected container changes.
- App icon and custom menu bar icon (vector PDF); falls back to a correctly sized SF Symbol template image when the custom asset is unavailable.
- Hover highlight on menu bar container rows using the system selection colour.
- App window activation when opening a container from the menu bar.
- Reusable build workflow in CI; compiled `.app` artifact attached to each release.
- MIT license and Apple `container` runtime acknowledgement.

### Fixed

- Dashboard split panes now fill the full available width via `GeometryReader`; previously floated narrow when no container was selected.
- Name and Image columns in the container and image tables stretch to absorb remaining horizontal space.
- Raw JSON in Inspect tabs rendered via `NSTextView` (via `SelectableMonospacedTextView`) to handle large payloads that caused SwiftUI layout freezes.
- Menu bar icon rendered at the correct point size as a template image; no longer oversized or missing colour inversion in dark menu bars.

### Changed

- Stale logs and inspect text are cleared immediately when the selected container changes, preventing a flash of the previous container's data.
- `SystemStatusGate`, `RawJSONView`, and table-sizing logic extracted into shared components reused across the Containers and Images sections.

## [1.0.0] - 2026-06-11

### Added

- Menu-bar popover showing system status, up to five running containers, and quick Logs / Shell / Stop actions per container.
- Start System and Stop System controls in the menu-bar popover and dashboard toolbar.
- Full dashboard window (`NavigationSplitView`) with an All / Running / Stopped sidebar and a sortable container table (Name, Image, State, CPU, Memory columns).
- Per-container detail panel with Overview, Logs (last 100 lines), Inspect (raw JSON), and Stats tabs.
- Container actions: Stop, Kill, Delete, Prune, and Open Shell (opens Terminal.app via AppleScript).
- Live stats polling every five seconds while the dashboard window is visible; quiet refresh (no loading spinner).
- CPU percentage derived from delta between two `container stats` samples (`cpuUsageUsec`).
- Settings pane with a CLI path override, persisted via `@AppStorage` and invalidating the binary cache on change.
- `ContainerRuntime` protocol with `ContainerCLIRuntime` (real) and `MockContainerRuntime` (canned data for UI work).
- `ProcessRunner` actor wrapping `Foundation.Process`: concurrent stdout/stderr reads to prevent pipe-buffer deadlocks; stdin set to `/dev/null` so interactive CLI prompts fail fast.
- Typed error mapping (`cliNotFound`, `systemNotRunning`, `commandFailed`, `decodingFailed`) — raw stderr is never shown in the UI.
- Binary discovery chain: UserDefaults override → `/usr/local/bin` → `/opt/homebrew/bin` → `which container`; result cached per override string in a `BinaryCache` actor.
- DTO layer (`CLIContainerDTO`, `CLIStatsDTO`) with all-optional fields to tolerate unknown future CLI keys; `FlexibleContainerDecoder` as the sole decode entry point.
- `TerminalLauncher` with injection-safe shell command generation: container id validated against `^[A-Za-z0-9._-]+$` before interpolation.
- Swift Testing test suites: `ContainerCLIModelsTests` (decoder against real fixture output), `StatsMergeTests` (CPU delta logic), `TerminalLauncher` tests, and `ContainerCLIRuntimeIntegrationTests` (skipped when CLI is absent).
- Fixture files in `Fixtures/` capturing real `container list`, `container stats`, `container inspect`, and `container system status` output.
- XcodeGen `project.yml` as the sole source of truth for the Xcode project (`.xcodeproj` is gitignored).
- App Sandbox disabled; `NSAppleEventsUsageDescription` declared for Terminal scripting.

[Unreleased]: https://github.com/open-southeners/ContainerApp/compare/1.12.0...HEAD
[1.12.0]: https://github.com/open-southeners/ContainerApp/compare/1.11.0...1.12.0
[1.11.0]: https://github.com/open-southeners/ContainerApp/compare/1.10.0...1.11.0
[1.10.0]: https://github.com/open-southeners/ContainerApp/compare/1.9.0...1.10.0
[1.9.0]: https://github.com/open-southeners/ContainerApp/compare/1.8.0...1.9.0
[1.8.0]: https://github.com/open-southeners/ContainerApp/compare/1.7.0...1.8.0
[1.7.0]: https://github.com/open-southeners/ContainerApp/compare/1.6.0...1.7.0
[1.6.0]: https://github.com/open-southeners/ContainerApp/compare/1.5.1...1.6.0
[1.5.1]: https://github.com/open-southeners/ContainerApp/compare/1.5.0...1.5.1
[1.5.0]: https://github.com/open-southeners/ContainerApp/compare/1.4.0...1.5.0
[1.4.0]: https://github.com/open-southeners/ContainerApp/compare/1.3.0...1.4.0
[1.3.0]: https://github.com/open-southeners/ContainerApp/compare/1.2.0...1.3.0
[1.2.0]: https://github.com/open-southeners/ContainerApp/compare/1.1.0...1.2.0
[1.1.0]: https://github.com/open-southeners/ContainerApp/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/open-southeners/ContainerApp/releases/tag/1.0.0

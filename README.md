<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Container app icon">
</p>

<h1 align="center">Container</h1>

<p align="center">
  Mac application UI for <a href="https://github.com/apple/container">Apple's <code>container</code></a>.
</p>

<p align="center">
  <a href="https://www.producthunt.com/products/containerapp?embed=true&amp;utm_source=badge-featured&amp;utm_medium=badge&amp;utm_campaign=badge-containerapp" target="_blank" rel="noopener noreferrer"><img alt="ContainerApp - Run, monitor, and manage Linux containers on your Mac | Product Hunt" width="250" height="54" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1360500&amp;theme=dark&amp;t=1797506822842"></a>
</p>

<table align="center">
  <tr>
    <td><img src="docs/images/menu-bar.png" width="270" alt="The menu-bar popover: CPU, memory and disk use, running containers with their CPU use, stopped containers"></td>
    <td><img src="docs/images/dashboard.png" width="485" alt="The dashboard window: the grouped sidebar with counts and the container system status, the containers list, and the Stats tab of a running container"></td>
  </tr>
</table>

Inspect, control and shell into containers without leaving the menu bar.

Container works alongside the `container` and `container-compose` command-line tools: containers, images and Compose projects you start in Terminal show up in the app, and the other way round. If the tools are missing, Container's setup window installs them for you.

## Installation

Add the [Open Southeners Homebrew tap](https://github.com/open-southeners/homebrew-tap), then install Container:

```bash
brew tap open-southeners/tap
brew install --cask open-southeners/tap/container-app
```

The cask installs Homebrew's `container` and `container-compose` with it.

Or download `ContainerApp-X.Y.Z.zip` from the [latest release](https://github.com/open-southeners/ContainerApp/releases/latest). On first launch, Container's **setup window** lists what's missing and installs it:

- **With Homebrew**: `brew install container container-compose`.
- **Without Homebrew**: Apple's signed `container` installer and the `container-compose` release, each checked against the checksum this version of Container pins ([how](docs/ARCHITECTURE.md#verifying-the-tools-it-installs)). macOS asks for your administrator password once.

It then installs the recommended Linux kernel and starts the container system. After Container updates itself, the same window offers to update the tools too (never without asking). It's also under **Container Tools…** in the app menu and Settings → General.

## Features

### Menu bar
- Icon with the number of running containers, a CPU sparkline and memory in use
- Container system status, with a CPU graph and memory for all containers
- **Pinned** containers first, then the running ones with their CPU use, and the stopped ones one click away
- Start or stop the container system, open the dashboard or Settings, quit

### Widgets
- **System** (small): running count, CPU graph and memory, like the menu bar
- **Container** (small): one container of your choice, with Start or Stop
- **Containers** (medium): the running containers with CPU and memory
- **Overview** (large): system, running and stopped containers, Refresh and Open Dashboard
- Tapping a container opens it in the dashboard; widgets update while Container is running

### Dashboard
- Sidebar grouped into Containers (All / Running / Stopped), Resources (Images, Volumes, Networks), Projects (Compose) and Runtime (System), with counts and the container system's status
- **Command palette** (⌘K) to reach any page or action, or a container, image or project by name; ⌘1–⌘8 switch pages and ⌥⌘1–⌥⌘4 the container panel's tabs
- **Container**, **Image**, **Compose** and **System** menus in the menu bar for whatever is selected, with keyboard shortcuts
- Containers list with live CPU and memory, and a search field (⌘F) for each page
- Per-container panel with **Overview**, **Environment**, **Logs** and **Stats** tabs, plus **Shell**, **Stop**, **Kill**, **Recreate** and **Delete**; **Pin** puts a container first in the menu bar and notifies you when it starts or stops outside Container
- **Run Container** with the common `container run` options plus advanced ones: create without starting, environment files, network aliases, tmpfs mounts, `/dev/shm` size, DNS settings, capabilities, resource limits and kernel arguments
- **Image updates**: pulled images are checked with their registries every few hours; images with a newer version and the containers on an older image are marked, and **Recreate** moves a container to the newest image with the same settings
- Live logs that follow the output as it's written, with a line filter, pause and the VM's boot log
- Clickable details on the Overview: ports open in the browser, bind mounts in Finder, the image in Images; the ID and addresses copy
- Stats for the last minute: CPU, memory, network and disk I/O
- **Images**: size, whether each image is in use, inspect, delete and prune; pull, tag, push, save, load, and **build** from a Dockerfile with BuildKit's output shown live; images built in Container offer **Rebuild** with the same settings
- **Volumes**: size, the containers using each one, create, delete and prune
- **Networks**: mode, subnet and the containers attached with their addresses; create, delete and prune
- **Compose**: register compose files, then **Up**, **Build** and stop whole projects or single services (needs `container-compose`)
- **System**: the container services' version and folders, the default kernel and its boot arguments, the running system's properties, and its own log (`container system logs`) with a period, an errors-only switch and a filter, leaving out the harmless closed-connection errors unless you ask for them

### Shortcuts and Spotlight
- **Start Container**, **Stop Container** and **Open Container** actions in Shortcuts, alongside **Add Compose Project** and **Build Image**
- Containers appear in Spotlight by name and image; choosing one opens it in the dashboard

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
- **General**: custom CLI paths, Docker aliases and About; **System**: `config.toml`; **Storage**: disk usage and pruning; **Network**: local DNS domains, subnets and registry logins
- Container system defaults from `config.toml`: CPUs and memory for containers, the builder and `container machine`, and Rosetta; saved changes offer a restart so they apply
- Optional `docker` / `docker compose` shell functions that forward to the container CLIs
- **Container Tools**: the installed `container` and `container-compose` versions, and the setup window that installs or updates them
- Custom paths for the `container` and `container-compose` binaries
- **Registry logins**: sign in to Docker Hub, GitHub and other registries for private images, in the same Keychain items `container registry login` uses
- **Disk usage** of images, containers and volumes, with how much pruning would free
- **Local DNS domains**: add or delete them (asks for an administrator password) and choose the default
- **Prune Everything**: stopped containers, unused volumes and networks, and dangling images in one sheet, with the space each frees
- **About Container** shows the version of every part of the container system, with **Copy Versions** for bug reports

## More

[Building, testing and contributing](CONTRIBUTING.md) · [How it works](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [Discussions](https://github.com/open-southeners/ContainerApp/discussions)

## License

Container is released under the [MIT License](LICENSE).

Container is an independent app and is **not affiliated with or endorsed by Apple**. It links Apple's [`container`](https://github.com/apple/container) and [`containerization`](https://github.com/apple/containerization) client libraries (Apache License 2.0) and their open-source dependencies; their licenses ship inside the app under Settings → **Open Source Licenses**. The `container` runtime itself is not bundled.

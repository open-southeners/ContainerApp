# Contributing to Container

Thank you for your interest in contributing! This document covers how changes get into Container: setup, issues, the pull request checklist, review and releases.

Questions and ideas go to [Discussions](https://github.com/open-southeners/ContainerApp/discussions); bugs, feature requests and agreed work go to [issues](https://github.com/open-southeners/ContainerApp/issues).

## Code of Conduct

This project follows the [Contributor Covenant Code of Conduct](CODE_OF_CONDUCT.md). By participating, you are expected to uphold this code.

## Getting Started

### Prerequisites

- **macOS 26** or later on Apple silicon
- **Xcode 26** or later
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**: `brew install xcodegen`
- Apple's **[`container`](https://github.com/apple/container)** installed, for running the app against a real system and for the integration tests. Not needed for the unit tests or demo mode.

### Development Setup

```bash
git clone https://github.com/open-southeners/ContainerApp.git
cd ContainerApp

# Generate the Xcode project (it's gitignored) and build
xcodegen generate
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' build

# Run the tests
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' test
```

Always pass `-destination 'platform=macOS,arch=arm64'` to scripted builds; without it `xcodebuild` picks a destination at random.

### Project Structure

```
ContainerApp/Models/       Flat UI models (containers, images, volumes, networks, prune, logs…)
ContainerApp/Runtime/      The ContainerRuntime seam: the real client, the CLI and the demo mock
ContainerApp/ViewModels/   ContainersViewModel, the app's single source of UI state
ContainerApp/Views/        SwiftUI views: Dashboard, Settings, MenuBar, About, Shared
ContainerApp/Utilities/    Compose parsing, the terminal launcher, Docker aliases…
ContainerAppTests/         Swift Testing suites
Fixtures/                  Captured CLI output the mapping tests decode
```

Data flows one way: view → `ContainersViewModel` → `ContainerRuntime` → the `container-apiserver`. [CLAUDE.md](CLAUDE.md) documents the architecture and the toolchain rules in detail (Swift 6 strict concurrency, Observation rather than `ObservableObject`, Swift Testing rather than XCTest).

## Development Workflow

### The Xcode project

The project is generated from `project.yml`. Never edit `ContainerApp.xcodeproj` by hand: edit `project.yml` and run `xcodegen generate`. New files under `ContainerApp/` are picked up automatically, but regenerate after adding or removing files.

### Demo mode

Debug builds started with `CONTAINER_APP_DEMO=1` use canned containers, images, volumes, networks and logs instead of the real container system. Use it for UI work and for every screenshot you share, so no real container names, paths or addresses show:

```bash
open --env CONTAINER_APP_DEMO=1 path/to/Debug/Container.app
```

### Running Tests

```bash
# Everything
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' test

# One suite
xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' \
  test -only-testing:ContainerAppTests/PrunePreviewTests
```

The integration suite (`ContainerAPIRuntimeIntegrationTests`) runs only when the `container` CLI is installed and the system is running, and skips otherwise. It creates and removes its own scratch containers, volumes and networks. **Tests must never prune or delete anything they didn't create**: a real prune deletes every stopped container or dangling image on the developer's Mac.

### Dependencies and licenses

Swift package versions are pinned in the root `Package.resolved`. To change one, run `scripts/update-packages.sh`, then commit `Package.resolved` together with the regenerated `ContainerApp/Resources/ThirdPartyNotices.txt`. Add a dependency only when it's mature and maintained, and say why in the pull request.

When bumping the `apple/container` pin in `project.yml`, rerun the integration tests against the oldest supported runtime, re-capture fixture output if its JSON changed, and update `Fixtures/README.md`.

## Making Changes

### Before You Start

- Look through [open issues](https://github.com/open-southeners/ContainerApp/issues) and [pull requests](https://github.com/open-southeners/ContainerApp/pulls) so you don't duplicate someone's work.
- **Recommended: work from an issue and get it assigned to you.** Comment on the issue you want to take (or open one); once it's assigned to you, others know it's taken.
- **Talk first about anything bigger:** a new page, a new dependency, a change to the `ContainerRuntime` seam, or a new hardened-runtime entitlement. The maintainers keep maintaining a feature long after it's merged, so an issue or discussion first avoids work that can't be merged.

### Keep Pull Requests Small

- **One task per pull request.** Small pull requests conflict less, are faster to review and can ship in separate releases.
- **Drafts are work in progress.** They aren't reviewed until you mark them ready.

### AI-Assisted Contributions

Contributions written with AI tools are welcome, and so are those written by hand. You're responsible for what you submit: you've built it, run it, read it, and can answer questions about it in review. AI agents follow [CLAUDE.md](CLAUDE.md).

### Pull Request Checklist

1. Fork the repository and create a branch from `main`. Keep **Allow edits by maintainers** ticked.
2. The tests pass (`xcodebuild … test`, see above).
3. New behaviour has a test that fails without it. Logic goes in the models, runtime or view model, where it can be tested, rather than in views.
4. UI changes include before and after screenshots taken in demo mode.
5. The pull request description has a **Release note** for anything a user would notice, written for users. Don't edit `CHANGELOG.md`: the maintainers write it from these notes when they release.
6. Commits are focused, one logical change each, with messages in the existing style: `fix: …`, `feat: …`, `docs: …`, `chore: …`, `refactor: …`, `test: …`, `ci: …`.
7. Open the pull request against `main`, linking the issue it closes.

### Review

- Every pull request is built and tested by CI on an arm64 Mac.
- Changes to the paths in [`.github/CODEOWNERS`](.github/CODEOWNERS) need the maintainer's review: CI and release workflows, build settings, entitlements, dependencies and these project documents.

## Issues and Milestones

Each issue gets a type: **Bug**, **Feature** or **Task**. The type says whether it's a bug or a feature, so there are no `bug` or `enhancement` labels. Where one fits, it gets an `area:` label too, or more than one:

- `area: containers`: the containers list and the container panel (overview, environment, logs, stats, shell).
- `area: images`: the Images page.
- `area: volumes`: the Volumes page.
- `area: networks`: the Networks page.
- `area: compose`: Compose projects and `container-compose`.
- `area: menu bar`: the menu bar icon and its menu.
- `area: settings`: the Settings window: system settings, storage, DNS, Docker aliases.
- `area: runtime`: talking to the container system: the API client, the `container` CLI, supported versions and errors.
- `area: tooling`: Xcode, XcodeGen, CI, signing and releases.

Other labels: `performance` (speed, memory or energy), `security` (leaks data or weakens an access rule; report vulnerabilities privately, as [SECURITY.md](SECURITY.md) says) and `refactor` (internal cleanup with no change in behaviour).

**Milestones say when.** There is one milestone per version, named like its tag (`x.y.z`). An issue or pull request in a milestone is planned for, or has shipped in, that release; one without a milestone is in the backlog. Only maintainers set milestones.

## Reporting Bugs

- Use the **Bug report** form on the [new issue](https://github.com/open-southeners/ContainerApp/issues/new/choose) page.
- Include the versions from **About Container → Copy Versions**, your macOS version and the steps to reproduce.
- If the same thing fails with the `container` CLI alone, it's a runtime bug: report it to [apple/container](https://github.com/apple/container/issues).
- Security vulnerabilities don't go in public issues: see [SECURITY.md](SECURITY.md).

## Feature Requests

Start a [discussion](https://github.com/open-southeners/ContainerApp/discussions) for an idea you want to talk through, or use the **Feature request** form for a concrete request. Describe the use case and the behaviour you expect.

## Release Process

Releases are automated with GitHub Actions. A maintainer bumps `MARKETING_VERSION` in `project.yml`, writes the release's `CHANGELOG.md` section from the merged pull requests' release notes, and pushes a tag `x.y.z` (no `v` prefix). The workflow builds the app, signs it with Developer ID, notarizes it and publishes a GitHub Release with the changelog section as its notes.

## License

By contributing, you agree that your contributions will be licensed under the [MIT License](LICENSE).

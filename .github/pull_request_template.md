<!-- See CONTRIBUTING.md for the pull request checklist. Mark the PR as a draft while it's a work in progress. -->

## What and why

<!-- What this changes and why. Link the issue it closes: "Closes #123". -->

## Release note

<!-- One or two sentences for users of the release: what changed for them. Write "None" for tests, refactors and contributor docs. Don't edit CHANGELOG.md: the maintainers write it from this note when they release. -->

## Screenshots

<!-- For changes to the UI: before and after, taken in demo mode (CONTAINER_APP_DEMO=1) so no real container names show. Delete this section otherwise. -->

## Checks

- [ ] `xcodebuild -scheme ContainerApp -destination 'platform=macOS,arch=arm64' test` passes
- [ ] New behaviour has a test that fails without it
- [ ] `Package.resolved` and `ThirdPartyNotices.txt` are regenerated, if a package changed

#!/usr/bin/env bash
# Updates the Swift packages to the newest versions project.yml allows, pins them in the
# committed Package.resolved and regenerates ThirdPartyNotices.txt to match.
#
#   scripts/update-packages.sh
#
# CI builds exactly the versions in Package.resolved (and caches them), so run this
# whenever project.yml's packages change or to pick up dependency updates, then commit
# Package.resolved and ContainerApp/Resources/ThirdPartyNotices.txt together.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
PROJECT_RESOLVED="ContainerApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

xcodegen generate --quiet
# Xcode keeps resolving to the versions it already has checked out, so start clean.
rm -f "${PROJECT_RESOLVED}"
DERIVED="$(xcodebuild -scheme ContainerApp -showBuildSettings 2>/dev/null \
  | sed -nE 's/^ *BUILD_DIR = (.+)\/Build\/Products$/\1/p' | head -1)"
if [[ -n "${DERIVED}" && -d "${DERIVED}/SourcePackages" ]]; then
  rm -rf "${DERIVED}/SourcePackages"
fi
xcodebuild -resolvePackageDependencies -scheme ContainerApp > /dev/null
cp "${PROJECT_RESOLVED}" Package.resolved

python3 scripts/generate-third-party-notices.py
git --no-pager diff --stat -- Package.resolved ContainerApp/Resources/ThirdPartyNotices.txt

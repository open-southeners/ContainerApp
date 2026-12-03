#!/usr/bin/env bash
# Signs Container.app with a Developer ID Application certificate (hardened runtime,
# secure timestamp), has Apple notarize it, staples the ticket and writes the zip
# that gets released.
#
#   scripts/sign-and-notarize.sh <path/to/Container.app> <output.zip>
#
# Environment:
#   SIGN_IDENTITY     Signing identity; default "Developer ID Application".
#   SIGN_KEYCHAIN     Keychain holding it (CI uses a temporary one); optional.
#   Notarization credentials, one of:
#     APPLE_ID + APPLE_PASSWORD + APPLE_TEAM_ID   Apple ID with an app-specific password (CI)
#     NOTARY_PROFILE                              a `notarytool store-credentials` profile
#   SKIP_NOTARIZE=1   Only sign (for checking the signature locally).
set -euo pipefail

APP="${1:?usage: sign-and-notarize.sh <Container.app> <output.zip>}"
ZIP="${2:?usage: sign-and-notarize.sh <Container.app> <output.zip>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENTITLEMENTS="${ROOT}/ContainerApp/ContainerApp.entitlements"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"

keychain_args=()
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
  keychain_args=(--keychain "${SIGN_KEYCHAIN}")
fi

echo "Signing ${APP} as \"${IDENTITY}\""
codesign --force --options runtime --timestamp \
  --entitlements "${ENTITLEMENTS}" \
  --sign "${IDENTITY}" ${keychain_args[@]+"${keychain_args[@]}"} \
  "${APP}"
codesign --verify --strict --deep --verbose=2 "${APP}"

rm -f "${ZIP}"
ditto -c -k --keepParent "${APP}" "${ZIP}"

if [[ "${SKIP_NOTARIZE:-}" == "1" ]]; then
  echo "Signed only (SKIP_NOTARIZE=1): ${ZIP}"
  exit 0
fi

if [[ -n "${APPLE_ID:-}" ]]; then
  credentials=(--apple-id "${APPLE_ID}" --password "${APPLE_PASSWORD:?}" --team-id "${APPLE_TEAM_ID:?}")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  credentials=(--keychain-profile "${NOTARY_PROFILE}")
else
  echo "error: set APPLE_ID/APPLE_PASSWORD/APPLE_TEAM_ID or NOTARY_PROFILE to notarize" >&2
  exit 1
fi

echo "Submitting for notarization"
RESULT="$(xcrun notarytool submit "${ZIP}" "${credentials[@]}" --wait --output-format json)"
echo "${RESULT}"
STATUS="$(/usr/bin/plutil -extract status raw - <<<"${RESULT}" 2>/dev/null || echo unknown)"
if [[ "${STATUS}" != "Accepted" ]]; then
  ID="$(/usr/bin/plutil -extract id raw - <<<"${RESULT}" 2>/dev/null || true)"
  [[ -n "${ID}" ]] && xcrun notarytool log "${ID}" "${credentials[@]}" || true
  echo "error: notarization finished as ${STATUS}" >&2
  exit 1
fi

# The ticket goes on the app, so the zip is made again after stapling.
xcrun stapler staple "${APP}"
xcrun stapler validate "${APP}"
spctl --assess --type execute --verbose=2 "${APP}"

rm -f "${ZIP}"
ditto -c -k --keepParent "${APP}" "${ZIP}"
echo "Signed and notarized: ${ZIP}"

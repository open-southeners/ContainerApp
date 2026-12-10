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
#   APPLE_TEAM_ID     Team of the identity; read from the identity's name when unset.
#                     It prefixes the App Group the app shares with its widgets.
#   Notarization credentials, one of:
#     APPLE_NOTARY_KEY_BASE64 + APPLE_NOTARY_KEY_ID + APPLE_NOTARY_ISSUER_ID
#                       an App Store Connect API key: the base64 of its .p8 file,
#                       its key ID and its issuer ID (CI)
#     NOTARY_PROFILE                              a `notarytool store-credentials` profile
#   SKIP_NOTARIZE=1   Only sign (for checking the signature locally).
set -euo pipefail

APP="${1:?usage: sign-and-notarize.sh <Container.app> <output.zip>}"
ZIP="${2:?usage: sign-and-notarize.sh <Container.app> <output.zip>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"

keychain_args=()
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
  keychain_args=(--keychain "${SIGN_KEYCHAIN}")
fi

TEAM_ID="${APPLE_TEAM_ID:-}"
if [[ -z "${TEAM_ID}" ]]; then
  TEAM_ID="$(security find-identity -v -p codesigning ${SIGN_KEYCHAIN:-} \
    | grep -F "${IDENTITY}" | head -1 | sed -nE 's/.*\(([A-Z0-9]{10})\)".*/\1/p')"
fi
if [[ -z "${TEAM_ID}" ]]; then
  echo "error: couldn't tell the team of \"${IDENTITY}\"; set APPLE_TEAM_ID" >&2
  exit 1
fi

# The entitlements files use Xcode's $(TeamIdentifierPrefix), which codesign doesn't
# expand: write copies with the team filled in.
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
entitlements() {
  sed "s/\$(TeamIdentifierPrefix)/${TEAM_ID}./g" "$1" > "${WORK}/$2"
  echo "${WORK}/$2"
}
APP_ENTITLEMENTS="$(entitlements "${ROOT}/ContainerApp/ContainerApp.entitlements" app.entitlements)"
WIDGET_ENTITLEMENTS="$(entitlements "${ROOT}/ContainerWidgets/ContainerWidgets.entitlements" widgets.entitlements)"

sign() {
  codesign --force --options runtime --timestamp \
    --entitlements "$1" \
    --sign "${IDENTITY}" ${keychain_args[@]+"${keychain_args[@]}"} \
    "$2"
}

# Code with no entitlements of its own, or (--preserve-metadata) the ones it was built with.
sign_nested() {
  codesign --force --options runtime --timestamp "$@" \
    --sign "${IDENTITY}" ${keychain_args[@]+"${keychain_args[@]}"}
}

# Inside out: Sparkle's helpers and framework, the widget extension, then the app
# around them. Sparkle's Downloader service is sandboxed with its own entitlements.
SPARKLE="${APP}/Contents/Frameworks/Sparkle.framework"
if [[ -d "${SPARKLE}" ]]; then
  echo "Signing ${SPARKLE} as \"${IDENTITY}\""
  sign_nested "${SPARKLE}/Versions/B/XPCServices/Installer.xpc"
  sign_nested --preserve-metadata=entitlements "${SPARKLE}/Versions/B/XPCServices/Downloader.xpc"
  sign_nested "${SPARKLE}/Versions/B/Autoupdate"
  sign_nested "${SPARKLE}/Versions/B/Updater.app"
  sign_nested "${SPARKLE}"
fi
WIDGETS="${APP}/Contents/PlugIns/ContainerWidgets.appex"
echo "Signing ${WIDGETS} as \"${IDENTITY}\""
sign "${WIDGET_ENTITLEMENTS}" "${WIDGETS}"
echo "Signing ${APP} as \"${IDENTITY}\""
sign "${APP_ENTITLEMENTS}" "${APP}"
codesign --verify --strict --deep --verbose=2 "${APP}"

rm -f "${ZIP}"
ditto -c -k --keepParent "${APP}" "${ZIP}"

if [[ "${SKIP_NOTARIZE:-}" == "1" ]]; then
  echo "Signed only (SKIP_NOTARIZE=1): ${ZIP}"
  exit 0
fi

if [[ -n "${APPLE_NOTARY_KEY_BASE64:-}" ]]; then
  (umask 077 && printf '%s' "${APPLE_NOTARY_KEY_BASE64}" | base64 --decode > "${WORK}/AuthKey.p8")
  credentials=(--key "${WORK}/AuthKey.p8" --key-id "${APPLE_NOTARY_KEY_ID:?}" --issuer "${APPLE_NOTARY_ISSUER_ID:?}")
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
  credentials=(--keychain-profile "${NOTARY_PROFILE}")
else
  echo "error: set APPLE_NOTARY_KEY_BASE64/APPLE_NOTARY_KEY_ID/APPLE_NOTARY_ISSUER_ID or NOTARY_PROFILE to notarize" >&2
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

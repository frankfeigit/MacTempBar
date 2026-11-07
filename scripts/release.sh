#!/usr/bin/env bash
# T3.3 — Developer ID sign + notarize build/MacTempBar.app.
#
# Usage:
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE=mactempbar-notary ./scripts/release.sh
#
# Nothing here hardcodes certificates, Apple IDs, passwords or Team IDs.
# NOTARY_PROFILE must be a notarytool keychain profile (create once with:
#   xcrun notarytool store-credentials mactempbar-notary ...).
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    echo "error: SIGN_IDENTITY is not set" >&2
    echo "usage: SIGN_IDENTITY=\"Developer ID Application: Name (TEAMID)\" \\" >&2
    echo "         [NOTARY_PROFILE=mactempbar-notary] ./scripts/release.sh" >&2
    exit 1
fi
NOTARY_PROFILE="${NOTARY_PROFILE:-mactempbar-notary}"

app=build/MacTempBar.app

# 1. Universal release build (ad-hoc signed by build_app.sh; we re-sign below).
./scripts/build_app.sh

# 2. Sign inner code before the outer bundle. Currently the only resource is
#    the SensorCore JSON bundle (no Mach-O), so this loop is normally empty.
while IFS= read -r -d '' inner; do
    echo "signing nested: $inner"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$inner"
done < <(find "$app" -type f \( -name '*.dylib' -o -perm -u+x \) ! -path "$app/Contents/MacOS/*" -print0)

# 3. Sign the app bundle: hardened runtime, timestamp, no --deep, no entitlements.
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"

# 4. Verify signature and hardened runtime flag.
codesign --verify --strict --verbose=2 "$app"
sig_info="$(codesign -dv --verbose=2 "$app" 2>&1)"
if [[ "$sig_info" != *"flags=0x10000(runtime)"* ]]; then
    echo "error: hardened runtime flag (0x10000) missing from codesign -dv output" >&2
    codesign -dv "$app" 2>&1 >&2
    exit 1
fi
codesign -dv "$app" 2>&1 >&2

# 5. Zip (ditto keeps the bundle metadata notarytool needs) and submit.
zip=build/MacTempBar-notarize-input.zip
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
echo "notarizing (profile: $NOTARY_PROFILE, may take a few minutes)..."
set +e
submit_output=$(xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)
submit_status=$?
set -e
echo "$submit_output"
if [[ $submit_status -ne 0 ]] || ! echo "$submit_output" | grep -q 'status: Accepted'; then
    # Print the detailed log explaining why, then fail.
    job_id=$(echo "$submit_output" | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | tail -1)
    if [[ -n "$job_id" ]]; then
        echo "--- notarytool log $job_id ---" >&2
        xcrun notarytool log "$job_id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fi
    echo "error: notarization failed" >&2
    exit 1
fi
rm -f "$zip"

# 6. Staple the ticket and build the versioned distribution zip.
xcrun stapler staple "$app"
version=$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' scripts/Info.plist)
if [[ -z "$version" ]]; then
    echo "error: could not read CFBundleShortVersionString from scripts/Info.plist" >&2
    exit 1
fi
dist=build/MacTempBar-$version.zip
rm -f "$dist"
ditto -c -k --keepParent "$app" "$dist"

# 7. Final checks: stapled ticket + Gatekeeper notarized-Developer-ID verdict.
xcrun stapler validate "$app"
spctl --assess --verbose=4 --type execute "$app"

echo
echo "Done: $dist"
echo "Please run:  open build/MacTempBar.app"
echo "then check the menu bar shows CPU/GPU/power/fan values (no '--'),"
echo "to confirm SMC/HID/IOReport reads still work under the hardened runtime."

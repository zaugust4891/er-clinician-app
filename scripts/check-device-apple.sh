#!/usr/bin/env bash
# Signed physical-iPhone smoke (Phase 5 Step 1 gate; gap G4 in
# docs/planning/phase5/phase5-mac-gaps-steps1-4.md).
#
# Runs the app-hosted ErNoteSmoke tests on a paired iPhone, signed with the
# team and bundle ID from ios/Config/Local.xcconfig. Debug runs every hosted
# test, including the device-only file-protection check; Release runs the
# production bridge smoke. The optimized panic test stays Simulator-only
# (scripts/check-bridge-apple.sh).
#
# -allowProvisioningUpdates lets Xcode register this device and the app IDs
# with the Apple Developer team, so only run it deliberately.
#
# Required: DEVELOPER_DIR, EXPECTED_XCODE_VERSION, EXPECTED_XCODE_BUILD (as for
# the other Apple scripts) and IOS_DEVICE_UDID (from `xcrun xctrace list devices`).
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Run this check on the Apple Silicon development Mac." >&2
    exit 1
fi
: "${IOS_DEVICE_UDID:?Set IOS_DEVICE_UDID to the phone UDID shown by xcrun xctrace list devices}"

local_config="ios/Config/Local.xcconfig"
setting() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$local_config" 2>/dev/null | tail -1; }
team="$(setting DEVELOPMENT_TEAM)"
bundle_id="$(setting ER_NOTE_BUNDLE_ID)"
if [[ -z "$team" ]]; then
    echo "Set DEVELOPMENT_TEAM in $local_config (it is gitignored)." >&2
    exit 1
fi
if [[ -z "$bundle_id" || "$bundle_id" == org.example.* ]]; then
    echo "Set ER_NOTE_BUNDLE_ID in $local_config to a reverse-DNS ID your team owns;" >&2
    echo "the placeholder org.example.ernote cannot be registered for device signing." >&2
    exit 1
fi

device_line="$(xcrun xctrace list devices 2>/dev/null \
    | sed -n '/^== Devices ==/,/^== Simulators ==/p' | grep -F "($IOS_DEVICE_UDID)" || true)"
if [[ -z "$device_line" ]]; then
    echo "Device $IOS_DEVICE_UDID is not connected. Pair it in Xcode (Window > Devices and" >&2
    echo "Simulators), trust this Mac, and enable Developer Mode on the phone." >&2
    exit 1
fi

# Evidence header: what ran, where, on which commit. No team ID or UDID.
device_name="${device_line% (*}"
commit="$(git rev-parse --short HEAD)"
if [[ -n "$(git status --porcelain)" ]]; then
    commit="$commit (dirty)"
fi
echo "== Device smoke evidence"
echo "Device: $device_name"
xcodebuild -version
echo "Commit: $commit"

scripts/build-xcframework.sh --check

project="$repo_root/ios/ErNote.xcodeproj"
destination="platform=iOS,id=$IOS_DEVICE_UDID"
overall=0
for configuration in Debug Release; do
    log="$(mktemp "$repo_root/target/apple-device-log.XXXXXXXX")"
    status=0
    xcodebuild -project "$project" -scheme ErNoteSmoke \
        -configuration "$configuration" -destination "$destination" \
        -derivedDataPath "$repo_root/target/apple-device/$configuration" \
        -allowProvisioningUpdates test >"$log" 2>&1 || status=$?
    if grep -q ER_FFI_PRIVATE_SENTINEL "$log"; then
        rm -f "$log"
        echo "Private sentinel appeared in device test output; output withheld." >&2
        exit 1
    fi
    cat "$log"
    if grep -q "Thread Performance Checker" "$log"; then
        echo "Thread Performance Checker reported a priority inversion (see output above)." >&2
        status=1
    fi
    rm -f "$log"
    echo "== $configuration on device: $([[ $status -eq 0 ]] && echo passed || echo FAILED)"
    [[ $status -eq 0 ]] || overall=$status
done
exit "$overall"

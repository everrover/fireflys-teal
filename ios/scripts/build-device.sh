#!/bin/zsh
# Debug build of fileER on a connected iPhone or iPad: build, install, launch.
# Much quicker than build-release.sh, which archives and exports a signed .ipa for keeps.
#
#   ios/scripts/build-device.sh                               # the one connected device
#   DEVICE=<udid> ios/scripts/build-device.sh                 # pick one of several
#   DEVELOPMENT_TEAM=ABCDE12345 ios/scripts/build-device.sh   # sign with another team
#   LAUNCH=0 ios/scripts/build-device.sh                      # build and install only
#
# The device needs to be plugged in, unlocked and paired (Trust This Computer), and the first launch
# of a development build needs the certificate trusted on the device itself:
# Settings › General › VPN & Device Management › your developer account › Trust.
# -allowProvisioningUpdates lets xcodebuild register the device and create the profile the first time.
# Output: ios/build/device/Build/Products/Debug-iphoneos/Deyli.app
set -euo pipefail
cd "$(dirname "$0")/.."

# Default: the team already saved in the Xcode project, so the signing team is never changed by this script.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(grep -m1 -o 'DEVELOPMENT_TEAM = [A-Z0-9]*' Deyli.xcodeproj/project.pbxproj | awk '{print $3}')}"
: "${DEVELOPMENT_TEAM:?No signing team in Deyli.xcodeproj. Set DEVELOPMENT_TEAM to your Apple team id (Xcode › Settings › Accounts).}"
BUNDLE_ID=local.deyli.app
APP=build/device/Build/Products/Debug-iphoneos/Deyli.app

# A device has two different ids: xcodebuild wants the hardware udid (00008150-...), devicectl its own
# identifier (4C9A304F-...). Resolve both, and refuse a disconnected device rather than let xcodebuild
# spend ten minutes timing out on "The developer disk image could not be mounted on this device."
# DEVICE may be either id, or the device's name.
eval "$(xcrun devicectl list devices --quiet --json-output /dev/stdout 2>/dev/null | python3 -c '
import json, shlex, sys
want = sys.argv[1]
for d in json.load(sys.stdin)["result"]["devices"]:
    name = d.get("deviceProperties", {}).get("name", "")
    ident, udid = d.get("identifier", ""), d.get("hardwareProperties", {}).get("udid", "")
    if want and want not in (name, ident, udid):
        continue
    conn = d.get("connectionProperties", {})
    print("\n".join("%s=%s" % kv for kv in (
        ("CTL_ID", shlex.quote(ident)), ("UDID", shlex.quote(udid)), ("DNAME", shlex.quote(name)),
        ("TUNNEL", shlex.quote(conn.get("tunnelState", "") or "")))))
    break
' "${DEVICE:-}")"
[[ -n "${UDID:-}" ]] || { echo "No ${DEVICE:+matching }device. Plug it in, unlock it, tap Trust, then check 'xcrun devicectl list devices'."; exit 1; }
[[ "$TUNNEL" != disconnected ]] || { echo "$DNAME is paired but disconnected. Plug it in (or put it on the same Wi-Fi) and unlock it."; exit 1; }
echo "Building for $DNAME ($UDID)"

# Do not run xcodegen here: it rewrites Deyli.xcodeproj and drops the signing team saved in it.

xcodebuild -project Deyli.xcodeproj -scheme Deyli -configuration Debug \
  -destination "platform=iOS,id=$UDID" -derivedDataPath build/device \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic \
  build | grep -E 'error:|warning: .*(sign|provision)|Signing Identity|Provisioning Profile|BUILD' || true
[[ -d "$APP" ]] || { echo "Build failed; run again without the grep to see the full log."; exit 1; }

xcrun devicectl device install app --device "$CTL_ID" "$APP"
echo "Installed ios/$APP on $DNAME"
if [[ "${LAUNCH:-1}" == 1 ]]; then
  # --terminate-existing replaces a running copy, which otherwise keeps the old behaviour.
  xcrun devicectl device process launch --device "$CTL_ID" --terminate-existing "$BUNDLE_ID" ||
    echo "Installed, but the launch failed. If this is the first development build on the device, trust the certificate: Settings › General › VPN & Device Management."
fi

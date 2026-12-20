#!/bin/zsh
# Debug build of fileER on an iPhone or iPad simulator: build, install, launch.
#
#   ios/scripts/build-sim.sh                                 # the default iPhone simulator
#   DEVICE='iPad Pro 11-inch (M5)' ios/scripts/build-sim.sh  # an iPad instead
#   PORT=53320 ios/scripts/build-sim.sh                      # avoid a clash with a desktop app on 53317
#   LAUNCH=0 ios/scripts/build-sim.sh                        # build and install only
#
# No signing team is needed: the simulator build is ad-hoc signed (CODE_SIGN_IDENTITY is "-" there).
# `xcrun simctl list devices available` names the simulators; DEVICE takes a name or a udid.
# Output: ios/build/sim/Build/Products/Debug-iphonesimulator/Deyli.app
set -euo pipefail
cd "$(dirname "$0")/.."

DEVICE="${DEVICE:-iPhone 17}"
BUNDLE_ID=local.deyli.app
APP=build/sim/Build/Products/Debug-iphonesimulator/Deyli.app

# Boot it first, so the build fails fast on a bad name and the launch has somewhere to go.
xcrun simctl list devices available | grep -qF "$DEVICE" || {
  echo "No available simulator called '$DEVICE'. Pick one from:"; xcrun simctl list devices available | grep -E '^    '; exit 1; }
xcrun simctl boot "$DEVICE" 2>/dev/null || true   # already booted is not an error
open -a Simulator

xcodebuild -project Deyli.xcodeproj -scheme Deyli -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath build/sim \
  build | grep -E 'error:|BUILD' || true
[[ -d "$APP" ]] || { echo "Build failed; run again without the grep to see the full log."; exit 1; }

xcrun simctl install "$DEVICE" "$APP"
# The simulator shares the Mac's network, so it collides with a desktop app on the default port.
[[ -n "${PORT:-}" ]] && xcrun simctl spawn "$DEVICE" defaults write "$BUNDLE_ID" deyli-port -int "$PORT"
echo "Installed ios/$APP on $DEVICE${PORT:+ (port $PORT)}"
if [[ "${LAUNCH:-1}" == 1 ]]; then
  xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true   # replace a running copy
  xcrun simctl launch "$DEVICE" "$BUNDLE_ID"
fi

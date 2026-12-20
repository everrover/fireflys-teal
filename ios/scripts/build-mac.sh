#!/bin/zsh
# Debug build of fileER for the MacBook (Mac Catalyst), signed with your Apple Development certificate.
#
#   ios/scripts/build-mac.sh                              # build, then open the app
#   OPEN=0 ios/scripts/build-mac.sh                       # build only
#   DEVELOPMENT_TEAM=ABCDE12345 ios/scripts/build-mac.sh  # sign with another team
#
# Catalyst always uses the data protection keychain, so the app needs the keychain-access-groups
# entitlement and a real team; ad-hoc signing ("Sign to Run Locally") cannot start it (-34018).
# -allowProvisioningUpdates lets xcodebuild create the Mac Catalyst profile the first time, which
# Xcode otherwise only does when the app is run from Xcode itself.
# Output: ios/build/mac/Build/Products/Debug-maccatalyst/Deyli.app
set -euo pipefail
cd "$(dirname "$0")/.."

# Default: the team already saved in the Xcode project, so the signing team is never changed by this script.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(grep -m1 -o 'DEVELOPMENT_TEAM = [A-Z0-9]*' Deyli.xcodeproj/project.pbxproj | awk '{print $3}')}"
: "${DEVELOPMENT_TEAM:?No signing team in Deyli.xcodeproj. Set DEVELOPMENT_TEAM to your Apple team id (Xcode › Settings › Accounts).}"
APP=build/mac/Build/Products/Debug-maccatalyst/Deyli.app

# Do not run xcodegen here: it rewrites Deyli.xcodeproj and drops the signing team saved in it.

xcodebuild -project Deyli.xcodeproj -scheme Deyli -configuration Debug \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath build/mac \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic \
  build | grep -E 'error:|warning: .*(sign|provision)|Signing Identity|Provisioning Profile|BUILD' || true
[[ -d "$APP" ]] || { echo "Build failed; run again without the grep to see the full log."; exit 1; }

# A running copy keeps serving the old behaviour, so replace it.
pkill -f 'Deyli.app/Contents/MacOS' 2>/dev/null || true
echo "Built ios/$APP"
[[ "${OPEN:-1}" == 1 ]] && open "$APP"

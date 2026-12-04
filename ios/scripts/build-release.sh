#!/bin/zsh
# Release build of fileER for iPhone and iPad: archive, then export a signed .ipa.
#
#   ios/scripts/build-release.sh                                         # .ipa for registered devices, team from the Xcode project
#   DEVELOPMENT_TEAM=ABCDE12345 METHOD=release-testing ios/scripts/build-release.sh   # Ad Hoc (paid team)
#   DEVELOPMENT_TEAM=ABCDE12345 METHOD=app-store-connect ios/scripts/build-release.sh # TestFlight / App Store (paid team)
#   INSTALL=1 ...                                                        # also install on the connected device
#
# METHOD defaults to "debugging" (development signing), the only one a free Personal Team can export.
# Output: ios/build/release/fileER.xcarchive and ios/build/release/export/fileER.ipa
set -euo pipefail
cd "$(dirname "$0")/.."

# Default: the team already saved in the Xcode project, so the signing team is never changed by this script.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-$(grep -m1 -o 'DEVELOPMENT_TEAM = [A-Z0-9]*' Deyli.xcodeproj/project.pbxproj | awk '{print $3}')}"
: "${DEVELOPMENT_TEAM:?No signing team in Deyli.xcodeproj. Set DEVELOPMENT_TEAM to your Apple team id (Xcode › Settings › Accounts).}"
METHOD="${METHOD:-debugging}"
OUT=build/release
rm -rf "$OUT"; mkdir -p "$OUT"

# Do not run xcodegen here: it rewrites Deyli.xcodeproj and drops the signing team saved in it.

xcodebuild -project Deyli.xcodeproj -scheme Deyli -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/fileER.xcarchive" \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic \
  archive | grep -E 'error:|warning: .*(sign|provision)|ARCHIVE' || true
[[ -d "$OUT/fileER.xcarchive" ]] || { echo "Archive failed; run again without the grep to see the full log."; exit 1; }

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>$METHOD</string>
  <key>teamID</key><string>$DEVELOPMENT_TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>stripSwiftSymbols</key><true/>
  <key>compileBitcode</key><false/>
</dict></plist>
PLIST

xcodebuild -exportArchive -archivePath "$OUT/fileER.xcarchive" -exportPath "$OUT/export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates | grep -E 'error:|EXPORT' || true
IPA=$(ls "$OUT"/export/*.ipa 2>/dev/null | head -1)
[[ -n "$IPA" ]] || { echo "Export failed."; exit 1; }
[[ "$IPA" == "$OUT/export/fileER.ipa" ]] || mv "$IPA" "$OUT/export/fileER.ipa"
echo "Built $OUT/export/fileER.ipa ($METHOD)"

if [[ "${INSTALL:-0}" == 1 ]]; then
  DEVICE=${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/connected|available \(paired\)/ {print $3; exit}')}
  [[ -n "$DEVICE" ]] || { echo "No connected device to install on."; exit 1; }
  xcrun devicectl device install app --device "$DEVICE" "$OUT/fileER.xcarchive/Products/Applications/Deyli.app"
fi

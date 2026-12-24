#!/bin/bash
# Archives the app and uploads it to TestFlight with the Apple account signed in to Xcode.
# The Mac must be unlocked. Raise CURRENT_PROJECT_VERSION in project.yml first.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
cat > "$work/options.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>J6P4W4L42B</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
xcodebuild -project DecentralIA.xcodeproj -scheme DecentralIA -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$work/derived" -archivePath "$work/DecentralIA.xcarchive" -allowProvisioningUpdates -quiet archive
xcodebuild -exportArchive -archivePath "$work/DecentralIA.xcarchive" -exportOptionsPlist "$work/options.plist" \
  -exportPath "$work/export" -allowProvisioningUpdates

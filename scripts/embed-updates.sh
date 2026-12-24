#!/bin/bash
# Follow Sparkle's manual sandbox signing order, innermost executable first.
set -euo pipefail
stage=$1
app=$2
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto "$stage/sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "$stage/sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
binary="$framework/Versions/B"
sign=(codesign --force --sign "${BUDRELAY_SIGN_IDENTITY:--}" --options runtime)
"${sign[@]}" "$binary/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$binary/XPCServices/Downloader.xpc"
"${sign[@]}" "$binary/Autoupdate"
"${sign[@]}" "$binary/Updater.app"
"${sign[@]}" "$framework"

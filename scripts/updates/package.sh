#!/bin/bash
# Build using public configuration only. No access to release signing keys.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/updates/release-config.sh
[[ $(uname -m) == arm64 ]] || { echo "Release builds require Apple silicon" >&2; exit 1; }
./build.sh "$argument"
app="build/$variant/BudRelay.app"
info="$app/Contents/Info.plist"
[[ $(plutil -extract SUPublicEDKey raw "$info") == "$key" ]]
for flag in SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction \
            SUEnableDownloaderService SUEnableInstallerLauncherService; do
    [[ $(plutil -extract "$flag" raw "$info") == true ]]
done
[[ $(plutil -extract SUEnableAutomaticChecks raw "$info") == false ]]
[[ $(plutil -extract SUAutomaticallyUpdate raw "$info") == false ]]
[[ $(plutil -extract SUSignedFeedFailureExpirationInterval raw "$info") == 0 ]]
# codesign --verify alone doesn't detect failures loading a framework.
[[ $("$app/Contents/MacOS/BudRelay" --verify-sparkle) == "$BUDRELAY_UPDATE_FEED" ]] || {
    echo "Sparkle startup or feed verification failed" >&2; exit 1;
}
bash scripts/package-app.sh "$argument"
out="build/updates/$edition"
mkdir -p "$out"
cp "build/$variant/$filename.pkg" "$out/"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$filename.zip"
check=$(mktemp -d "${TMPDIR:-/tmp}/budrelay-verify.XXXXXXXX")
trap 'rm -r "$check"' EXIT
ditto -x -k "$out/$filename.zip" "$check"
codesign --verify --deep --strict "$check/BudRelay.app"
cmp "$info" "$check/BudRelay.app/Contents/Info.plist"
cmp "$app/Contents/MacOS/BudRelay" "$check/BudRelay.app/Contents/MacOS/BudRelay"

#!/bin/bash
# Configure the temporary Xcode project only. The normal build has no updater.
set -euo pipefail
stage=$1
feed=${BUDRELAY_UPDATE_FEED:-}
key=${BUDRELAY_UPDATE_KEY:-}
if [[ ! "$feed" =~ ^https://[^/?#@[:space:]]+/[^[:space:]]+$ || ! "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
    echo 'Updates require an HTTPS BUDRELAY_UPDATE_FEED and a Base64 Ed25519 BUDRELAY_UPDATE_KEY.' >&2
    exit 1
fi
bash scripts/updates/fetch-sparkle.sh "$stage"

plist="$stage/BudRelay/Info.plist"
plutil -insert SUFeedURL -string "$feed" "$plist"
plutil -insert SUPublicEDKey -string "$key" "$plist"
plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
plutil -insert SURequireSignedFeed -bool YES "$plist"
plutil -insert SURequireFeedBundleIdentifier -bool YES "$plist"
plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$plist"
plutil -insert SUEnableAutomaticChecks -bool NO "$plist"
plutil -insert SUAutomaticallyUpdate -bool NO "$plist"
plutil -insert SUEnableDownloaderService -bool YES "$plist"
plutil -insert SUEnableInstallerLauncherService -bool YES "$plist"
plutil -insert 'com\.apple\.security\.temporary-exception\.mach-lookup\.global-name' -json \
    '["de.shyim.BudRelay-spks","de.shyim.BudRelay-spki"]' "$stage/BudRelay/BudRelay.entitlements"

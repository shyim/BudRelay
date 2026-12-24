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
# Sparkle 2.11.1, archive and checksum from upstream Package.swift.
url=https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip
curl --fail --silent --show-error --location --proto '=https' --retry 2 --max-time 120 "$url" -o "$stage/sparkle.zip"
(cd "$stage" && echo 'a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  sparkle.zip' | shasum -a 256 -c -)
ditto -x -k "$stage/sparkle.zip" "$stage/sparkle"

plist="$stage/BudRelay/Info.plist"
plutil -insert SUFeedURL -string "$feed" "$plist"
plutil -insert SUPublicEDKey -string "$key" "$plist"
plutil -insert SUEnableAutomaticChecks -bool NO "$plist"
plutil -insert SUEnableDownloaderService -bool YES "$plist"
plutil -insert SUEnableInstallerLauncherService -bool YES "$plist"
plutil -insert 'com\.apple\.security\.temporary-exception\.mach-lookup\.global-name' -json \
    '["de.shyim.BudRelay-spks","de.shyim.BudRelay-spki"]' "$stage/BudRelay/BudRelay.entitlements"

#!/bin/bash
# Ad-hoc builds have no Team ID for the default library validation rule.
# Require the exact signed Sparkle slice instead. macOS always allows
# system libraries. Developer ID builds keep normal Team ID validation.
set -euo pipefail
framework=$1
constraint=$2
entitlements=$3
codesign --verify --strict --deep "$framework"
hash=$(codesign -d --arch "$(uname -m)" -vvv "$framework" 2>&1 | sed -n 's/^CDHash=//p')
[[ $hash =~ ^[0-9a-f]{40}$ ]] || { echo "Missing Sparkle code hash" >&2; exit 1; }
plutil -create xml1 "$constraint"
plutil -insert cdhash -data "$(printf %s "$hash" | xxd -r -p | base64)" "$constraint"
codesign --validate-constraint "$constraint"
plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool YES "$entitlements"

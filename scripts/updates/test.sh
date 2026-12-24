#!/bin/bash
# Exercise the complete standard release pipeline using a disposable key.
# Run in a copy so no persistent key file, app or build output is replaced.
set -euo pipefail
cd "$(dirname "$0")/../.."
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/budrelay-release-test.XXXXXXXX")
trap 'rm -r "$tmp"' EXIT
cp -R BudRelay BudRelay.xcodeproj Widget scripts build.sh LICENSE "$tmp/"
cd "$tmp"
swift - <<'SWIFT' > "$tmp/seed"
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.publicKey.rawRepresentation.base64EncodedString().write(toFile: "scripts/updates/standard.pub", atomically: true, encoding: .utf8)
print(key.rawRepresentation.base64EncodedString())
SWIFT
for invalid in v1.2 v01.2.3 v1.100.0 v1.2.3-rc1 v0.0.0; do
    if bash scripts/updates/release-config.sh standard "$invalid" 2>/dev/null; then
        echo "Accepted invalid tag $invalid" >&2; exit 1
    fi
done
bash scripts/updates/package.sh standard v1.2.3
BUDRELAY_ED_KEY="$(cat "$tmp/seed")" bash scripts/updates/sign.sh standard v1.2.3
source scripts/updates/release-config.sh standard v1.2.3
[[ $build == 10203 ]]
dir=build/updates/standard
(cd "$dir" && shasum -a 256 -c SHA256SUMS-standard)
verify=(swift scripts/updates/verify.swift "$dir/$feed" "$dir/$filename.zip" "$base/download/$tag/$filename.zip")
"${verify[@]}"
if BUDRELAY_UPDATE_KEY="$(cat scripts/updates/ldac.pub)" "${verify[@]}" 2>/dev/null; then
    echo "Accepted signature for the wrong edition" >&2; exit 1
fi
printf X | dd of="$dir/$filename.zip" bs=1 seek=0 conv=notrunc 2>/dev/null
if "${verify[@]}" 2>/dev/null; then
    echo "Accepted changed archive" >&2; exit 1
fi
echo "Sparkle startup, signing, edition isolation and integrity checks passed"

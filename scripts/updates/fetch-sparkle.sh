#!/bin/bash
set -euo pipefail
stage=$1
# Sparkle 2.11.1, archive and checksum from upstream Package.swift.
url=https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip
curl --fail --silent --show-error --location --proto '=https' --retry 2 --max-time 120 "$url" -o "$stage/sparkle.zip"
(cd "$stage" && echo 'a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  sparkle.zip' | shasum -a 256 -c -)
ditto -x -k "$stage/sparkle.zip" "$stage/sparkle"

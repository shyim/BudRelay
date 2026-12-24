#!/bin/bash
set -euo pipefail
app=$1
extension="$app/Contents/PlugIns/BudRelayBatteries.appex"
mkdir -p "$extension/Contents/MacOS"
cp Widget/Info.plist "$extension/Contents/Info.plist"
# Match Xcode's app extension entry point. macOS must initialize the
# extension host before calling Swift's Widget.main().
xcrun swiftc -O -warnings-as-errors -parse-as-library -application-extension \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -target "$(uname -m)-apple-macosx15.4" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -module-name BudRelayBatteries BudRelay/BatteryWidgetMessage.swift Widget/BatteriesWidget.swift \
  -o "$extension/Contents/MacOS/BudRelayBatteries"
nm -u "$extension/Contents/MacOS/BudRelayBatteries" | grep -F '_NSExtensionMain' >/dev/null
plutil -replace CFBundleShortVersionString -string "${BUDRELAY_VERSION:-1.0}" "$extension/Contents/Info.plist"
plutil -replace CFBundleVersion -string "${BUDRELAY_BUILD_NUMBER:-1}" "$extension/Contents/Info.plist"
codesign --force --sign "${BUDRELAY_SIGN_IDENTITY:--}" --options runtime --entitlements Widget/Batteries.entitlements "$extension"
codesign --force --sign - --preserve-metadata=entitlements,flags "$app"
codesign --verify --strict --deep "$app"

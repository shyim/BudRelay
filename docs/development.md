[BudRelay](../README.md)

# Build and package BudRelay

## Local development

Install Xcode and use macOS 15.4 or later. From the checkout, run

```bash
./build.sh test
./build.sh
open build/Release/BudRelay.app
```

Open `BudRelay.xcodeproj` to work on the Mac app. The build script works in a temporary copy of the project, embeds the battery widget and signs the app locally. The tests use recorded advertisement and control data and need no hardware.

BudRelay uses its own sandbox (`de.shyim.BudRelay`). On first launch, grant Bluetooth access and set up any preferences, login items, widgets and Shortcuts you want to use. Quit any previous earbud control app before connecting so only one app opens the Sony control channel.

## Local installers

After building, run `bash scripts/package-app.sh` for the regular app or `bash scripts/package-app.sh ldac` for the LDAC build. The script verifies the existing app, creates a versioned installer beside it, unpacks the result and verifies the embedded app again. Both variants install `/Applications/BudRelay.app`. Choose one variant and quit the running app before installing. The LDAC driver remains a separate setup step under **Settings → Audio**.

By default the installer is unsigned and intended for local testing. Set `BUDRELAY_INSTALLER_IDENTITY` to an installed Developer ID Installer identity for package signing. The application signing identity is separate. Packaging leaves the app, driver, audio settings and update feed unchanged.

## Signing and optional updates

By default both builds use ad-hoc signatures. macOS can ask for Bluetooth permission again after replacement. If Audio Controls shows **Waiting for Bluetooth permission**, choose **Allow** in the macOS prompt. You can also check **System Settings → Privacy & Security → Bluetooth**. To keep a consistent code identity across releases, set `BUDRELAY_SIGN_IDENTITY` to an installed Apple code-signing identity. The app, widget and LDAC helper use the same identity. Keep the bundle identifier and signing team consistent. Privacy permissions remain under macOS control.

Plain local builds omit the updater. Release builds set both `BUDRELAY_UPDATE_FEED` (HTTPS appcast URL) and `BUDRELAY_UPDATE_KEY` (public Ed25519 key). The script checks the [Sparkle 2.11.1 archive checksum](https://github.com/sparkle-project/Sparkle/blob/2.11.1/Package.swift) and embeds [sandboxed services](https://sparkle-project.org/documentation/sandboxing/). The app requires a signed feed with its bundle identifier and verifies updates before extraction. Each edition uses its own key. The feed verification requirement never expires. Keep the signing keys backed up. Losing a key requires a manual reinstall of that edition.

Ad-hoc builds have no Apple Team ID. When embedding Sparkle in an ad-hoc build, the app replaces Team ID library validation with an [Apple library constraint](https://developer.apple.com/documentation/security/applying-launch-environment-and-library-constraints) pinned to the bundled Sparkle code hash. Hardened Runtime and App Sandbox stay enabled. Developer ID builds keep the default Team ID check.

Choose **BudRelay → Check for Updates…** for a manual check. Automatic checks and installation on quit are opt-in under **Settings → General**. Turn off LDAC before updating.

## Protocol references

For ordinary Bluetooth audio, the adapter matches the selected Core Audio output to an already paired device and checks the A2DP Audio Sink service. Battery reads use optional IOBluetooth properties on a worker queue. If a Sony or Fast Pair service appears after the initial probe, its profile takes priority.

Discovery uses [Google Fast Pair service data](https://developers.google.com/nearby/fast-pair/specifications/service/provider). Sony controls use [MDR v2 over RFCOMM](https://github.com/Omega-Destroyer/PairFree/blob/main/docs/sony/PROTOCOL.md).
The [MDR v2 peripheral protocol](https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T2.hpp) describes the connected device list and source selection messages.

## Device support

The active Core Audio output must match the full address of a paired, connected device. `DeviceManager` looks up cached RFCOMM service records on a worker after Bluetooth is ready. The route identity stays separate from the discovered services. Late replies for another output are discarded.

- Register a vendor in [DeviceProfile.swift](../BudRelay/DeviceProfile.swift) using `DeviceAdapter`. Provide its service UUID, optional advertisement labels and a dedicated protocol implementation. Keep the [Fast Pair Message Stream](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) available independently.
- For Sony, [SonyCapabilities.swift](../BudRelay/SonyCapabilities.swift) checks the protocol reply, model, table flags and function revisions. An unknown model stays read-only. New profiles can reuse ANC function `6D` revision `0B` and preset function `57` revision `13` only when the replies match the parsers. The [MDR table 1 definitions](https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T1.hpp) describe the battery and sound layouts.
- Add synthetic tests to [DeviceProfileTests.swift](../Tests/DeviceProfileTests.swift) for matching, missing and conflicting reports. Check unsolicited notifications and attempted writes. Document physical-device results separately from simulated compatibility.

## Continuous integration

[CI](../.github/workflows/ci.yml) runs on pull requests, pushes to `main` and manual dispatches. The test job uses the offline suite. Two Apple silicon macOS jobs build and package the standard and LDAC variants independently. A fourth job runs a disposable-key signing test for the standard edition. Run it locally on Apple silicon with `bash scripts/updates/test.sh`. No installer runs during CI. The LDAC job uses Rust and Cargo and fetches the pinned btpipe and libldac sources.

To check changes to the workflows locally, run `actionlint .github/workflows/*.yml` and `shellcheck -S warning -x build.sh scripts/*.sh scripts/updates/*.sh`. The macOS build and package commands are in [Contributing](../CONTRIBUTING.md).

## Draft a release

1. Review the changelog and check CI on the intended commit. Use a new, increasing tag such as `v1.2.3`. The numeric build is `major × 10000 + minor × 100 + patch`, so 1.2.3 becomes 10203. Major accepts up to four digits, minor and patch up to two each.
2. Push the tag to GitHub. The [release workflow](../.github/workflows/release.yml) builds standard and LDAC installers on Apple silicon, launches each app with `--verify-sparkle` before Bluetooth setup, and verifies the package and ZIP payloads. A separate job per edition runs Sparkle’s `generate_appcast` and `sign_update --verify`. It checks the enclosure signature against the public key, release URL, version and file size. Only the final draft job has release write access.
3. Review both installers, both update ZIPs, both appcasts and `SHA256SUMS`. Download the seven assets into an empty directory and run `shasum -a 256 -c SHA256SUMS`. Test the installers on a Mac. Check the [LDAC distribution notes](ldac.md#limitations-and-distribution) and the signing status before publishing.
4. Publish manually as the latest stable release to activate the two [latest release asset links](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases). Always include both `appcast-standard.xml` and `appcast-ldac.xml`. Each feed points at a ZIP under that exact version tag. Drafts and prereleases do not advance the stable feeds. Until the first publication the feed URLs are unavailable.

The workflow signs Sparkle updates. Its apps are ad-hoc signed and the installers have no Developer ID signature or notarization. macOS may block them on first install. For notarized distribution, sign and notarize the final app before archiving, sign and notarize the installer, then regenerate and verify the corresponding feed and checksums. Replacing a ZIP invalidates its signed enclosure.

### Release keys and local recovery

The checked-in files under `scripts/updates/*.pub` contain only public keys. Each signing job receives one Actions secret in the signing step. Keep repository write access and tag creation limited to trusted maintainers. CI on branches and pull requests uses disposable keys.

| Edition | Sparkle Keychain account | Actions secret |
| --- | --- | --- |
| Standard | `de.shyim.BudRelay.standard` | `BUDRELAY_STANDARD_ED_KEY` |
| LDAC | `de.shyim.BudRelay.ldac` | `BUDRELAY_LDAC_ED_KEY` |

For a new repository, use [Sparkle’s key tools](https://sparkle-project.org/documentation/#eddsa-ed25519-signatures) with a distinct account per edition. Save each public key in the matching `.pub` file and transfer only that account’s private key to the corresponding Actions secret through standard input. Keep private keys out of Git, workflow artifacts and logs. Never regenerate keys during a release build.

To prepare a local release using the existing Keychain account, run the following with the intended tag. Replace `standard` with `ldac` for the experimental edition. These commands write to `build/updates/` without publishing or installing anything.

```sh
bash scripts/updates/package.sh standard v1.2.3
BUDRELAY_USE_KEYCHAIN=1 bash scripts/updates/sign.sh standard v1.2.3
```

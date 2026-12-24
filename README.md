<p align="center">
  <img src="BudRelay/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="112" alt="">
</p>

<h1 align="center">BudRelay</h1>

<p align="center">
  Check headphone batteries, adjust sound and switch compatible earbuds between your Mac and phone.
</p>
<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#compatibility">Compatibility</a> ·
  <a href="docs/switching.md">Switching guide</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/controls-dark.png">
    <img src="docs/images/controls-light.png" width="732" alt="BudRelay Audio Controls showing two connected devices, three battery readings, playback, noise cancellation and a ten-band EQ">
  </picture>
  <br>
  <em>Audio Controls with sample device names and battery levels.</em>
</p>

## Quick start

You need macOS 15.4 or later and Xcode. To build and open the standard app, run these commands in Terminal.

```sh
git clone https://github.com/shyim/BudRelay.git
cd BudRelay
./build.sh
open build/Release/BudRelay.app
```

1. Allow Bluetooth access. Pair your headphones in **System Settings → Bluetooth** and select them under **Sound → Output**.
2. For phone switching on a Sony WF-1000XM6, enable **Earbud Settings → General → Multipoint** and connect your phone too.
3. Click the earbuds in the menu bar. Under **Connected Devices**, select your phone or **This Mac**. Both stay connected. Switching alone leaves playback paused if it was paused.

Already paired but missing from the scan? Select the earbuds as the Mac’s sound output or try [reconnecting](docs/setup.md#reconnect-your-earbuds).

## Updates

[GitHub release builds](https://github.com/shyim/BudRelay/releases) use Sparkle. If your current copy has no **Check for Updates…** menu item, install your chosen release edition once. The standard and experimental LDAC editions follow separate signed feeds. Updates replace the app and leave the optional audio driver alone.

Choose **BudRelay → Check for Updates…** or opt in to automatic checks in **Settings → General**. Turn off LDAC before installing an update. The source build above keeps the updater off. See [release setup](docs/development.md#draft-a-release) for signing and installation details.

## Everyday controls

The WF-1000XM6 supports the full set below. Other devices show the controls BudRelay can verify.

<img align="right" src="docs/images/menu-dark.png" width="220" alt="Sound menu with sample devices and listening modes">

- **Switch sources.** Press **⌘3** with BudRelay in front, or let it [switch automatically](docs/switching.md#automatic-switching) when a Mac app starts playing and your phone is idle.
- **Adjust your sound.** Change noise cancellation, transparency and the ten-band EQ. Save [profiles](docs/sound.md#adaptive-sound-profiles) for different apps.
- **Check the battery.** See the headset level or separate left, right and case levels, set alerts and add the [battery widget](docs/batteries.md#battery-widget).
- **Control playback.** Use [global shortcuts](docs/sound.md#global-shortcuts-and-launch-at-login) or [Apple Shortcuts](docs/sound.md#apple-shortcuts).
- **Find a nearby earbud.** Take both earbuds out of your ears before you [play a locating sound](docs/setup.md#find-my-earbuds).

<br clear="right">

## Compatibility

BudRelay checks the paired device behind the selected audio output. You can rename the headphones in macOS. Sony controls require a compatible service, a model reply and supported functions. Multipoint handoff, advanced settings, playback controls and the optional LDAC route are currently limited to the WF-1000XM6 profile.

| Device or setup | Support |
| --- | --- |
| Sony WF-1000XM6 | Tested with Mac audio, Sony controls, battery readings and multipoint switching. Some readings depend on what the earbuds report. |
| Sony WF-1000XM5, WH-1000XM5, WH-1000XM6, LinkBuds, LinkBuds S, Fit and Open | Experimental profiles tested with simulated replies. On MDR v2, battery and codec readings depend on the device. Listening modes and EQ presets require matching command formats. |
| Other Sony devices with MDR v2 | Read-only Sony information, including battery and codec when available. BudRelay skips older MDR protocols. |
| Google Fast Pair devices | Discovery when advertised. Compatible paired devices can also report left, right and case batteries over the Message Stream. Pairing happens in macOS. |
| Paired Bluetooth headphones with A2DP | Reconnect, signal strength and a single battery level when macOS supplies it. Tested battery and signal on the MINISO-MS216. [Battery alerts, history and widget](docs/batteries.md#bluetooth-headphones) use that level. |
| Other Bluetooth audio outputs | Volume and headset microphone mute when macOS exposes the corresponding controls. |
| Apple silicon Mac | Tested with standard Bluetooth and the separate [experimental LDAC build](docs/ldac.md). |
| Intel Mac | Standard build unverified. LDAC testing is limited to Apple silicon. |

## Reference

[Setup and troubleshooting](docs/setup.md) · [Sound](docs/sound.md) · [Switching](docs/switching.md) · [Battery and diagnostics](docs/batteries.md) · [Privacy](docs/privacy.md) · [Build and package](docs/development.md)

Run `./build.sh test` to exercise the offline tests. See [Contributing](CONTRIBUTING.md) for test guidance and [Security](SECURITY.md) for private reports.

## License and credits

BudRelay is [MIT licensed](LICENSE) and includes work by Dhruv Chhabra. See [third-party notices](BudRelay/ThirdPartyNotices.txt) and [LDAC distribution notes](docs/ldac.md#limitations-and-distribution).

BudRelay is independent of Sony and Google. Google Fast Pair is a trademark of Google LLC.

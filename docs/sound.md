[BudRelay](../README.md)

# Sound and playback

## Controls

- **Standard Bluetooth headphones** use Mac audio controls. Mute is available when macOS provides a writable microphone control for the same headset. Noise control, EQ and device playback buttons require a compatible control service.
- **Volume** adjusts the active Bluetooth output when macOS exposes a writable volume control. The slider follows changes made with the keyboard or Control Center.
- **Other Sony headphones** may offer listening modes and preset selection when BudRelay recognizes the device and its command formats. See [compatibility](../README.md#compatibility).
- **Sony WF-1000XM6** earbuds also support Noise Cancellation, Transparency, Off, device-reported EQ presets and left/right battery readings. Select a saved EQ preset to switch to it without modifying its curve.
- **Batteries** shows left, right and case percentages in Audio Controls, the menu and Device Info → Battery. A lightning bolt and a label such as **Left earbud charging** appear when the earbuds report charging. A dash means the current level is unavailable.
- **Menu bar** opens a compact Sound panel. Adjust volume, choose a listening mode, or change EQ presets with the main window closed. Click the device name for Audio Controls, **Audio Devices…** to browse, or **More (•••)** to scan, open settings, or quit.
- **Keyboard** uses ⌘1 for audio controls, ⌘2 for devices, ⌘R to start or stop a scan, and ⌘, for settings.
- **Equalizer** plots the ten levels the earbuds report for the selected preset. Click the sliders button next to the preset to edit a curve.

If noise control doesn’t respond with one earbud, check **Earbud Settings → General → Noise Control with One Earbud** or wear both earbuds. If Sony controls are busy, close Sony | Sound Connect and click **Retry**. BudRelay shares one Sony connection across its windows and menu bar. The controls target the default device name `WF-1000XM6` and match it to the active output by Bluetooth address.

## Customize Sound

Open **Device → Customize Sound** (⌘4), use the sliders button next to Equalizer, or choose **Customize Sound…** in the menu bar panel. BudRelay reads supported controls from the selected WF-1000XM6. It checks changes against a fresh reply from the earbuds.

- **Equalizer** starts with the selected preset. Adjust ten bands from 31 Hz to 16 kHz in steps from −6 to +6. **Flat** sets all ten to zero. **Revert** discards your draft. Moving sliders keeps changes local. Choose **Save As…** and confirm to replace and activate Custom, User 1, or User 2. Selecting an existing preset in the picker applies it immediately.
- **Transparency** sets the ambient level and **Voice Focus** without changing the current listening mode. Select Transparency in Audio Controls to hear the effect.
- **Speak-to-Chat** lowers music when you speak. When enabled, you can choose sensitivity and how long the earbuds wait before ending a conversation.
- **DSEE Extreme** switches between Auto and Off. The status shows whether the effect is active when reported by the earbuds.
- **Codec** shows the active Bluetooth codec reported by the earbuds in Audio Controls, Customize Sound and the menu bar. It disappears when the codec is unknown.

## Earbud Settings

Open **Device → Earbud Settings** (⌘6) or choose **Earbud Settings…** from the More (•••) menu in Audio Controls or the menu bar. Select the WF-1000XM6 as the Mac’s normal Bluetooth output. BudRelay reads the available settings from the earbuds and checks each change by requesting the value again.

- **General** shows the active codec and lets you prioritize Sound Quality, Stable Connection or Low Latency (Beta). Use **Multipoint** to connect to one or two devices. Pause playback and finish calls before changing priority or multipoint. The earbuds may reconnect. Pause When Removed and Auto Power Off are independent. This model offers **When Removed** and **Never** for power. Sony describes [about 15 minutes of inactivity outside the ears](https://helpguide.sony.net/mdr/2985/v1/en/contents/F020_Turning_off_the_headset.html).
- **Power** shows Battery Care and Auto Power Save when the earbuds report them. The tested WF-1000XM6 reports an 80% charging target and a 20% power-saving threshold. These values come from the earbuds. Enabling Auto Power Save lets the earbuds decide when to start saving power. The **Power Saving** row shows whether the effect is currently active. The Mac’s low-battery warning is independent. See [Sony’s guide to battery settings](https://helpguide.sony.net/mdr/2985/v1/en/contents/F002_Using_the_Sound_Connect_app.html).
- **Profiles** saves noise control, EQ preset and Speak-to-Chat choices for Mac playback, playback on another device and idle time. Each setting starts at **Keep Current**. See **Adaptive Sound Profiles** below.
- **Touch Controls** shows the [touch actions](https://helpguide.sony.net/mdr/2985/v1/en/contents/F013_About_the_touch_sensor.html) for each earbud. Select Left or Right, then choose a preset. **Custom** lets you assign single, double and triple taps and a long press. When both earbuds use **Noise Control & Quick Access**, they share the single-tap noise modes and the double- and triple-tap services.
- **Quick Access** uses numeric service IDs. Choose **Name Services…** for local labels, **Swap Taps** to exchange double and triple taps, or **Reset Taps** to restore the reported defaults. Swap and reset use a single confirmed write when both assignments are supported. This pair reports a default of 0 and an existing assignment of 1, with no named catalog. BudRelay remembers the IDs it has seen for this pair locally. To add a service, [link and assign it in Sony Sound Connect](https://helpguide.sony.net/mdr/2985/v1/en/contents/F002_Using_the_Sound_Connect_app.html) on the phone, close Sound Connect and refresh Earbud Settings. Pick a service under **Touch Controls → Noise Control & Quick Access**. BudRelay preserves the other tap and leaves phone linking alone.
- **Voice** controls voice guidance and its volume separately from media. Use Sony Sound Connect to change the voice language.
- **Calls** lets you configure microphone mute by touch, the microphone-off tone, head gestures and sidetone. When touch mute is enabled, [end calls on the phone or in the calling app](https://helpguide.sony.net/mdr/2985/v1/en/contents/F048_Functions_for_a_phone_call.html).
- **Live Mac mute** is the mic button beside the volume percentage in Audio Controls and the menu bar panel. It appears when the same Bluetooth headset is the Mac’s default input and output and macOS offers a writable mute control. It affects the Mac input only. A call app can have a separate mute state or use a different microphone.

## Adaptive Sound Profiles

1. Open **Earbud Settings → Profiles** (⌘6). Choose **This Mac**, a paired device, **Other Device**, **Idle** or **Add App…**, then set one or more options. Edits are saved locally for this pair. Choosing an EQ preset keeps the saved curve intact.
2. Use **Apply Now** to try the selected profile. It changes sound on the current earbuds without changing the playback device, volume or player state.
3. Turn on **Adaptive Sound Profiles** for automatic changes. BudRelay applies the matching profile after two seconds of playback or five seconds paused or stopped. Brief pauses preserve manual changes. The named source profile takes priority over **Other Device**. Enable multipoint to read the device list. Rules follow a hash of the device identifier even when the name changes. Only the local Mac sees per-app rules. Resetting the last profile turns automation off.

An app profile takes precedence over **This Mac**. **Keep Current** leaves that setting alone. With automation enabled and app rules saved, BudRelay checks which apps send audio to these earbuds about once per second during Mac playback. If multiple matching apps play, the current one keeps priority until it stops. Without a current match, the first matching bundle identifier in sorted order wins. If no app matches, **This Mac** applies. Browser tabs and helper processes can share an app identity. Only the selected apps’ bundle identifiers and profile settings are saved locally. Choose **Remove App** to delete a rule.

Profiles use Sony’s playback status and active source. They require no location or motion data. They work independently of automatic device switching and keep the control connection open while enabled. Calls, LDAC and output changes interrupt automation. Auto Power Save can make some effects unavailable. BudRelay checks each change before sending the next one. If a change fails, earlier confirmed changes stay in place.

## Playback controls

When the XM6 still reports playback on this Mac but two consecutive checks find no app sending audio to the selected earbuds, BudRelay shows **Mac audio idle** and stops counting listening time. This observation never starts or pauses media. Playback commands and automatic switching still use the Sony reports.

Audio Controls and the menu bar show the active source and playback state. Use **Previous**, **Play/Pause**, and **Next** to control the player through the earbuds. If the player shares a track title and artist, BudRelay shows them while connected. Some players ignore remote commands or don't share metadata. Volume still adjusts the Mac output.

With BudRelay in front, press **⌘⌥P** for play/pause, **⌘⌥←** or **⌘⌥→** for previous or next, and **⌘3** to switch to the other connected source. The Device menu lists the available commands. Playback and source changes are disabled when the earbuds report a call.

Choose **Device → Playback Options → Pause When Earbuds Are Removed** to change the setting on supported earbuds. The same options are in the **•••** menu beside Connected Devices.

## Global shortcuts and launch at login

In **BudRelay → Settings → Shortcuts**, enable **Use global shortcuts** to control the current source from another app. Choose a modifier set and select a key for each action, or choose **Off** to release it. **Reset Keys** restores the defaults. They work with the window closed. Calls and LDAC block commands. Reconnect and Use This Mac also work with an offline saved pair.

| Action | Default | Alternate |
| --- | --- | --- |
| Play or pause | ⌃⌥⌘Space | ⌃⇧⌘Space |
| Previous track | ⌃⌥⌘← | ⌃⇧⌘← |
| Next track | ⌃⌥⌘→ | ⌃⇧⌘→ |
| Switch between connected devices | ⌃⌥⌘↑ | ⌃⇧⌘↑ |
| Noise cancellation | ⌃⌥⌘N | ⌃⇧⌘N |
| Transparency | ⌃⌥⌘T | ⌃⇧⌘T |
| Next EQ preset | ⌃⌥⌘E | ⌃⇧⌘E |
| Reconnect earbuds | ⌃⌥⌘R | ⌃⇧⌘R |
| Use This Mac | Off | Off |

If a shortcut is unavailable, choose the other modifier keys or clear the conflict and click **Retry**. BudRelay releases the whole set if any shortcut fails to register.

In **Settings → General**, turn on **Launch at login** to open this build when you sign in to your Mac. If macOS requests approval, choose **Open Login Items…**. The switch follows the system registration. Neither global shortcuts nor launch at login is enabled by default.

## Apple Shortcuts

Search for **BudRelay** in Shortcuts after launching the app. **Get Earbud Batteries** returns the three charge readings as text. **Reconnect Earbuds** restores the saved pair or refreshes the Sony controls. **Use This Mac** also requests and checks Mac playback ownership. **Set Earbud Noise Control** and **Set Earbud Equalizer** request an available mode or preset and check the reply. These actions require Bluetooth and work independently of the global keyboard shortcuts switch.

See also [switching playback](switching.md) and [experimental LDAC](ldac.md).

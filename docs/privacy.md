[BudRelay](../README.md)

# Privacy and local storage

BudRelay stores preferences and history locally. The optional widget shares battery information with local processes as described in [Battery widget](batteries.md#battery-widget).

- BudRelay keeps up to 80 connection events from the last 24 hours on your Mac. Each entry contains a timestamp, a predefined event and, for a recovered interface stall, its duration. The log excludes names, Bluetooth addresses and playback details.
- The optional 30-day comparison saves daily shared listening duration and percentage drops for each side. It works independently of the 24-hour setting for individual readings.
- Device information remains local to your Mac. A profile stores your nickname, whether the headset uses standard Bluetooth monitoring, any recognized Sony model and firmware, and the last connection time under a hash of the output identifier. Signal strength stays in memory. Battery history across launches is optional.
- No analytics or tracking are implemented
- No internet connection is required for core functionality

## Playback and switching

BudRelay reads audio activity flags to help decide when to switch. It does not record audio for that check. App rules use app identifiers. The list of paired playback devices, including their names and Bluetooth addresses, stays in memory while connected. A preferred source is remembered using a hash.

## Managing saved data

Under **Device Info → Battery**, use **Clear History** for the current pair. Disabling 24-hour storage removes the saved individual readings across pairs. Under **Usage**, disabling 30-day totals deletes those totals for the selected pair. Connection events have their own **Clear History** button under **History**.

## Network access

Local builds omit the updater by default. Release builds contact GitHub Releases for the selected edition’s Sparkle feed when you check manually or enable automatic checks. Automatic downloads require a separate opt-in. Building optional components can download their source or archives. The experimental LDAC build adds a [shared virtual audio output](ldac.md#limitations-and-distribution).

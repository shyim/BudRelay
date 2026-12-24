# Changelog

## Unreleased

## 1.0.0 (draft)

### Added

- The standard and LDAC releases use separate signed Sparkle feeds. Check manually or opt in to automatic checks and installation on quit.

- Standard Bluetooth headphones can reconnect and show signal strength and one macOS battery reading. The menu, low battery alerts, widget and 24-hour chart support a single battery.
- BudRelay identifies the selected device by its Bluetooth services and checks Sony MDR features before showing controls.
- Experimental profiles cover the WF-1000XM5, WH-1000XM5, WH-1000XM6 and selected LinkBuds. Compatible over-ear headphones show a single battery level.
- Fast Pair earbuds can report left, right and case battery levels independently of Sony controls.
- BudRelay now has its own macOS identity, menu bar controls, battery widget, app icon and Apple Shortcuts actions.
- Sony WF-1000XM6 controls include noise cancellation, ambient sound, ten-band EQ, touch assignments and sound profiles.
- Multipoint supports manual handoff, automatic switching, returning to the previous device and per-app exceptions.
- Battery views distinguish charging, missing readings and last reported values. Optional local history compares battery drain over time.
- Connection history records recovery attempts, Bluetooth timeouts and stalls. Use **Device Info → History → Copy Log** to inspect events.
- The optional Apple silicon build supports experimental LDAC playback and recovery to Mac Bluetooth.

### Fixed

- LDAC packaging now finds the audio driver with Cargo 1.100 and with a custom Cargo target directory.

### First launch

Quit other earbud control apps before opening BudRelay. BudRelay starts with fresh preferences and an empty history. Allow Bluetooth access when prompted, then set up login, widgets and shortcuts as needed.

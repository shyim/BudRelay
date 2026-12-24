# Reporting a security issue

Keep reports private. If the repository offers **Security → Advisories → Report a vulnerability**, use that form. Otherwise, contact the maintainer through a private channel you already share. If you have no private channel, open a public issue asking only for a confidential contact method. Leave technical details out of the request.

Include the affected commit or build, macOS version, app variant, impact and a minimal reproduction using devices you control. Mention whether the LDAC driver, automatic updates or widget sharing were enabled. Never attach signing credentials, Bluetooth addresses, raw captures or unreviewed logs.

## Scope

The project is in development. Reports against the current main branch are the easiest to reproduce. There are no published support windows for older builds.

BudRelay uses the macOS App Sandbox. Review the [widget sharing limits](docs/batteries.md#battery-widget), [local storage](docs/privacy.md) and [experimental LDAC driver](docs/ldac.md#limitations-and-distribution) before enabling those features. The driver runs outside the app sandbox.

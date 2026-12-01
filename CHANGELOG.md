# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions: [SemVer](https://semver.org/).
The version number is `MARKETING_VERSION` in `project.yml`.

## [Unreleased]

### Removed
- "Use my location": the app does not find the city from the Mac location and does not ask for location access. You select the city manually. Locations that used it keep their last city.

### Changed
- New app window, as in Passwords: a sidebar with location tiles (icon, color, name, current status) and a "Settings" group (General, Data Sources). The "+" button in the sidebar toolbar adds a location.
- A location has an icon and a color. The "New Location" sheet has the same form as "Edit".
- A location opens as an overview with the same data as the widgets: the alert level, start and length, the all clear, today's alerts; the power state now, up next, the day strips for today and tomorrow, today's statistics, GAV / SGAV. To change the settings, click "Edit" in the header, then "Done" or "Cancel".
- General settings: Open at Login, Language and Time Format as menus, Quit.
- In English, the app shows English names of oblasts, raions and cities (official names of oblasts, national transliteration for the others).
- Date and time controls use the app language and time format, not the system locale.
- Each location has a main switch for schedule notifications and a main switch for alert notifications.
- Outage schedules work only for the Mykolaiv oblast. For a city in a different oblast, the schedule notifications are off, and the location and the outage widget tell that the schedules do not work for this oblast.
- The Dock icon shows while the window is open. When you close the window, the app goes back to the background without a Dock icon.

### Fixed
- The app shows its name "Red Light, Green Light" in Finder, Spotlight, Login Items and Activity Monitor. Before, it showed "OutageWidgets". The file is now "Red Light, Green Light.app". The app moves the login item to the new path automatically.
- Two locations with the same outage group got the scheduled notifications (summary, warnings) two times. Now locations with the same group or the same city get each notification one time.
- The app starts in the background without a window at login. Before, the window opened when macOS started the app again after a restart.

## [0.1.0] - 2026-12-01

The first version in git.

### Power outages (off.energy.mk.ua)
- Outage schedule for a GPV group. The app updates it each 15 min and after the Mac wakes.
- Small, medium and large widgets. Medium has the new design from Figma: the current status, "Up next", a day strip of 48 slots. The background is one opaque gradient for the light and dark themes.
- Large widget: day statistics (no power, power on, longest outage).
- GAV and SGAV: notifications when they start and end. The app checks them each minute.
- Notifications about schedule changes and about outages that start soon.

### Air raid alerts (alerts.in.ua)
- Alert level for the city (yellow / red), possible alert in the oblast, all clear.
- Notifications about an alert, a level increase, the all clear and a possible alert. The text does not give the threat type: the level already shows it.
- Alert widget (current design). The new design "Air alert · Medium · v2" is in Figma. It is not in the code yet.
- Alert statistics for the day from the API history.
- The API token is only in the Keychain. The window does not show it.
- The app checks the alerts a maximum of one time each minute, and the history each 15 min.

### Locations
- A location has a city (manual or from geolocation), a GPV group, a GAV queue, an SGAV queue, outage notifications and alert notifications.
- A widget only selects a location.
- The app moves the old settings (queue subscriptions and the alert city) into locations automatically.

### Settings
- Language: Ukrainian, English, system (if not Ukrainian or English: Ukrainian).
- Time format: 24-hour, 12-hour, system (if not known: 24-hour).

### Build
- `scripts/build.sh`: the build number is the time of the last file change. `--install` registers the app again and restarts `chronod`. This prevents a skeleton widget.

[Unreleased]: https://github.com/neideltern/red-light-green-light/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/neideltern/red-light-green-light/releases/tag/v0.1.0

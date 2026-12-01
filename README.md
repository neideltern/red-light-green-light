# Red Light, Green Light

macOS widgets for power outage schedules and air raid alerts in Ukraine.

> **Outage schedules: only the Mykolaiv oblast.** The app gets the schedules from Mykolaivoblenergo (off.energy.mk.ua). There is no free national API for the other oblasts ([research](docs/research-national-outage-apis.md)). Air raid alerts work for all of Ukraine.

A native app for macOS 14 and later. It shows widgets on the desktop and in Notification Center, and sends notifications about power outages (Mykolaivoblenergo, [off.energy.mk.ua](https://off.energy.mk.ua/)) and air raid alerts ([alerts.in.ua](https://alerts.in.ua/)).

## Features

- **Background agent.** The app has no Dock icon and no menu bar item (`LSUIElement`). It starts at login and runs in the background.
- **Outage schedules (Mykolaiv oblast only).** For a city in a different oblast, the schedule notifications are off and the app tells that the schedules do not work there. The app updates the schedule each 15 min (`NSBackgroundActivityScheduler`) and after the Mac wakes.
- **GAV / SGAV.** The app checks the emergency schedules each minute and sends a notification when they start or end.
- **Locations.** You make locations in the app: city, GPV group, GAV / SGAV queues and notifications. A widget only selects a location in "Edit Widget".
- **Air raid alerts.** You select the city in the location (oblast → hromada) or the app finds it from geolocation. The app keeps the API token in the Keychain. The app checks the alerts a maximum of one time each minute.
- **Alert widget.** Level, start time, length, all clear, possible alert in the oblast. The large widget shows the alert statistics for today (from the API history).
- **Outage widget.** Small, medium and large sizes. The large widget shows the statistics for today: no power, power on, the longest outage.
- **Language and time format.** Ukrainian / English / system (if the system language is not Ukrainian or English: Ukrainian). 24-hour / 12-hour / system (if not known: 24-hour). The settings apply to the window, the widgets and the notifications (`L10n` in OutageKit).

## Documentation

| File | Content |
|---|---|
| [CHANGELOG.md](CHANGELOG.md) | Changes in each version |
| [TODO.md](TODO.md) | Planned tasks and known bugs |
| [docs/](docs/README.md) | API research, notifications, widget design guidelines, glossary |

The widget designs are in Figma (the file key is `FIGMA_FILE_KEY` in `.env`, page "Outage widget v2").

## Structure

| Path | Content |
|---|---|
| `Packages/OutageKit` | API clients, models, schedule normalization, diff, notification texts and planning, shared storage. No UI. Has tests. |
| `App/` | The agent app: background loop, notifications, window with locations. |
| `Widget/` | The WidgetKit extension: small / medium / large, location selection (`SelectQueueIntent`, `SelectPlaceIntent`). |
| `project.yml` | The Xcode project description for XcodeGen. |

The app and the widget share data through JSON files in the App Group `<DEVELOPMENT_TEAM>.<BUNDLE_ID_PREFIX>.outagewidgets`.

## Build

Copy `.env.example` to `.env` and set your Apple Developer Team ID and bundle ID prefix. `.env` is not in git. The build puts these values into the generated Xcode project, Info.plist and entitlements files. These files are also not in git.

```bash
cp .env.example .env
```

Install XcodeGen:

```bash
brew install xcodegen
```

Build the app:

```bash
scripts/build.sh
```

`scripts/build.sh --install` also copies the app to /Applications and starts it again.

Run the tests:

```bash
cd Packages/OutageKit && swift test
```

Always build with `scripts/build.sh`. The script sets the build number (`CFBundleVersion`) to the time of the last change of the source files. macOS caches the widget list and reads it again only after `CFBundleVersion` changes. With a constant number, new widgets do not show in the gallery, and the descriptions stay from the old build.

If you build in Xcode, load `.env` first (`set -a; . ./.env; set +a; xcodegen generate`). Increase `CURRENT_PROJECT_VERSION` in `project.yml` when you change the widgets.

## First start

1. Start "Red Light, Green Light" from /Applications. The window opens.
2. Permit notifications (or go to "System Settings → Notifications → Red Light, Green Light").
3. On the "Locations" tab, click "Add Location". Set the city, group, GAV / SGAV and notifications. To find your queue, enter your address on [off.energy.mk.ua](https://off.energy.mk.ua/).
4. On the "Data sources" tab, paste the alerts.in.ua token ([get a token](https://alerts.in.ua/api-request)).
5. Add a widget: right-click the desktop → "Edit Widgets" (or "Edit Widgets" in Notification Center). Then select the location in "Edit Widget".

When you close the window, the app continues to run. The window opens when you start the app or click a widget. At login, the app starts without a window. To stop the app fully, click "Quit" in the window.

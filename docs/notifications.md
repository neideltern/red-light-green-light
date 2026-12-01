# Notifications

`OutageKit` makes all the texts ([Notifications.swift](../Packages/OutageKit/Sources/OutageKit/Notifications.swift)). The tests are in [OutageKitTests.swift](../Packages/OutageKit/Tests/OutageKitTests/OutageKitTests.swift).

The examples below show the English texts. The app also has a Ukrainian localization (default).

## Settings: locations in the app

You set the locations on the "Locations" tab of the app window. A location has these items:

- A name.
- A city for alerts: a hromada from the alerts.in.ua table. You select it manually or from geolocation.
- A GPV group, a GAV queue and an SGAV queue.
- Outage notifications: each type separately, the summary time, and the warning lead time (10 / 15 / 30 / 60 min).
- Alert notifications: alert, all clear, possible alert.

The app saves the locations in the App Group (`places.json`, model `Place` in [Places.swift](../Packages/OutageKit/Sources/OutageKit/Places.swift)).

- Schedules exist only for the Mykolaiv oblast ([research](research-national-outage-apis.md)). For a city in a different oblast, the app does not save the queues, turns off the schedule notifications (the switch is off and not available) and tells that the schedules do not work for the selected oblast. The outage widget shows the same note.
- Each location has a main switch for schedule notifications and a main switch for alert notifications. When a main switch is off, the location gets no notifications of that group. The other settings stay.
- Locations with the same group join into one subscription (`QueueWatch.merge`) for the immediate and the scheduled notifications. Locations with the same city join into one alert target (`AlertTarget.from`): one status calculation and one notification. A notification type is on if it is on in one or more of these locations. Thus, notifications do not repeat.
- API requests do not repeat: one `active.json` request each minute covers all cities, one history request covers one oblast, one schedule update covers all queues.
- Alerts: one `active.json` request each minute covers all cities. The history for statistics needs one request for each oblast. The app sends these requests in sequence.
- Update from an old version: the queue subscriptions become locations. The city from the alerts tab goes into the first location. If the city is not in the Mykolaiv oblast, it becomes a separate location (`PlaceMigration`).

The widgets ("Outage schedule", "Air raid alert") have only one parameter in "Edit Widget": "Location". The old parameters `queue` / `gavQueue` / `sgavQueue` are removed. An attempt to hide them with `parameterSummary` stopped the location selection. A widget without a selected location shows the first applicable location.

### Why you cannot set notifications in the widget

First, the notification settings were in the widget, and the app read the queues from the widgets on the desktop. This did not work: WidgetKit cannot reliably tell which widgets are on the desktop.

- `WidgetCenter.getCurrentConfigurations` gives the configurations of deleted widgets. On 29.11.2026 (macOS 27.2), there were no widgets of the app on the screen. The method always gave three (1.1, 3.1, 3.1). An app restart and `killall chronod` did not help. Other developers tell the same: [Apple Developer Forums 671248](https://developer.apple.com/forums/thread/671248), [661838](https://developer.apple.com/forums/thread/661838), [Shopify Engineering](https://shopify.engineering/lessons-building-ios-widgets).
- Calls to `timeline(for:in:)` also do not prove that a widget is on the desktop. `chronod` keeps timelines by the key "size + configuration hash" and makes them again for deleted widgets. After `reloadAllTimelines()`, requests came for the same three configurations, but there were no widgets.
- `WidgetInfo` and the timeline context have no instance identifier and no visibility flag. WidgetKit has no "widget deleted" signal. Thus, it is not possible to filter out deleted widgets.

Each notification is about one queue. The notifications are grouped by queue (`threadIdentifier = queue.<id>`).

There are two mechanisms:

- **Events** (`ScheduleDiff` → `NotificationComposer.immediate`): the app sends them immediately after an update if the new snapshot is different from the old snapshot. The first start gives no events.
- **Scheduled** (`NotificationPlanner.plan`): local notifications with a calendar trigger. After each update and each settings change, the app removes all scheduled notifications (`ow.plan.*`) and adds them again. The limit is 60 (macOS permits 64).

The app compares only the selected queues and only the slots that did not pass. A change between OFF and SURE_OFF is not a change: for the user, the two mean "outage".

| # | Type | When | Title | Text |
|---|---|---|---|---|
| 1 | Day summary | At the time from the queue settings (default 07:00, Kyiv) for each known day | `Today's schedule, 29.11` | `Group 3.1: outages 08:00–10:00, 16:00–17:00; possible 14:00–16:00` or `Group 3.1: no outages scheduled` |
| 2 | Schedule changed | The status of one or more future slots of a selected queue changed | `Schedule changed: today, 29.11` | `Group 3.1: cancelled 09:00–10:00; new outage 14:00–15:30; possible outage 15:30–16:00` (maximum 3 changes, then `and N more`) |
| 3 | Schedule for tomorrow added | A new day is in the response | `Schedule added for tomorrow, 30.11` (`Schedule published for today, 29.11` if it is today) | As in the summary |
| 4 | Outage in 30 min | `leadMinutes` before a change to "outage" or "possible" | `Outage in 30 min` / `Possible outage in 30 min` | `Group 3.1: 14:00–16:00` |
| 5 | Power back in 30 min | `leadMinutes` before a change to "power on" | `Power back in 30 min` | `Group 3.1: power from 10:00 until 14:00` (without "until" if the next schedule is not known) |
| 6 | Outages cancelled | A day with future outages is not in the API, or all its future slots became "power on" | `Outages cancelled: today, 29.11` | `Group 3.1: no more outages scheduled.` |

Change texts (item 2):

| Before → after | Text |
|---|---|
| power on → outage | `new outage 14:00–15:30` |
| power on → possible | `possible outage 14:00–15:30` |
| outage / possible → power on | `cancelled 09:00–10:00` |
| possible → outage | `18:00–19:00 is now an outage` |
| outage → possible | `18:00–19:00 is now possible` |

Warnings (items 4, 5):

- Changes at midnight work if the two days are known. If the schedule for tomorrow is not available, the app does not schedule the change at 00:00.
- "Possible → outage" gives a separate warning ("Outage in 30 min"). "Outage → possible" gives no warning.
- If the warning time passed (for example, the schedule changed 10 min before the outage), the app does not send the warning. Item 2 tells about the change.

## GAV / SGAV: start and end

- The app checks the status of the GAV queues (type 1) and the SGAV queues (type 2) **each minute** (`/api/outage-queue/by-type/{1,2}`, field `enabled`). It also checks them at each full update.
- GAV / SGAV have no timetable. Thus, the notification gives only the fact and the time: "GAV 3 applied" / "GAV 3 lifted".
- You select the GAV and SGAV queues of the address in the location. The switch "GAV / SGAV: start and end" is on by default.
- A notification comes only when the status changes between two checks. The first start without an old snapshot sends nothing.
- Logic: `EmergencyEvents.diff` / `EmergencyEvents.notifications` (OutageKit), called in `AppModel.notifyEmergency`.

## Air raid alerts

- Alert started (yellow or red level), level increased from yellow to red, all clear (with the alert length), possible alert (an alert in the oblast, but not in the city).
- The text does not give the threat type (drones, missiles). The alert level already shows it.
- Example: title `Air raid alert · red level`, text `Mykolaiv · since 10:05`.
- Logic: `AirAlertEvents` (OutageKit).

## Open questions

- **"What changed" text** (item 2): the current text is above. Options: show the new full schedule instead of the difference, or the difference + the full schedule.
- **Cancellation** (item 6): if the API gives an empty array for a short time (a server failure), the app sends an incorrect cancellation. Option: send a cancellation only after two updates in sequence confirm it.
- Send a summary if the day has no outages?

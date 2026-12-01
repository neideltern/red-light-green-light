# Research P0 + P1

Date: 2026-11-29. Environment: macOS 27.2, Xcode 27.2.

## P0. Technology

### Requirements

| Requirement | Solution |
|---|---|
| Widgets on the desktop / in Notification Center | **WidgetKit + SwiftUI** (Widget Extension). There is no other way: Electron, Tauri and Übersicht cannot make system widgets. Language: Swift. |
| A widget cannot exist alone | A Widget Extension is always inside a container app (.app). |
| No Dock icon and no menu bar item | `LSUIElement = YES` (Application is agent) in Info.plist, no `NSStatusItem`. The app can show a settings window, but there is no Dock icon. |
| Update each 15–30 min + notifications about changes | A background process of the app (see below). The widget itself cannot do this. |
| Widget redraw | Shared data in an **App Group** + `WidgetCenter.shared.reloadTimelines(ofKind:)` from the background process. |

### Why the widget cannot update and send notifications itself

- `TimelineProvider` / `AppIntentTimelineProvider` permits network access in `timeline(...)`, but the system controls the reload frequency (a budget of approximately 40–70 reloads each day, not guaranteed). The system reads `.after(date)` only as a request.
- An extension runs for some seconds and has strict memory limits. It is not a reliable place for API polling and the "before → after → notification" logic.

### Recommended architecture

```
Red Light, Green Light.app  (agent: LSUIElement, no Dock icon, no menu bar)
├── Background mode: start at login with SMAppService.mainApp.register()
│   └── NSBackgroundActivityScheduler (interval 15 min, tolerance ~5 min)
│       1. GET /api/v2/schedule/active (+ /outage-queue/by-type/{1,2,3})
│       2. normalize → compare with the old snapshot
│       3. changes → UNUserNotificationCenter (local notifications)
│       4. write the snapshot to the App Group container
│       5. WidgetCenter.reloadTimelines(...)
├── Settings window (opens when the user starts the .app)
│   └── address / queue selection, notification permission, "start at login"
├── OutageWidget.appex (WidgetKit)
│   └── reads the snapshot from the App Group, makes a timeline of 30-min slots
└── Shared Swift Package: OutageKit (API client, models, diff, render models)
```

Important points:

- **The schedule is known in advance.** Thus, the widget makes a timeline entry for each 30-min slot boundary (current slot, "outage in 1 h 20 min"). The widget redraws at the correct time without the network. The network is necessary only to update the schedule.
- **Widget settings** (macOS 14+): `AppIntentConfiguration` with a parameter (`AppEnum` or `AppEntity` with `EntityQuery`). The user selects the value in "Edit Widget" and does not open the app. The address search (district → settlement → street → building) is easier in the app window. The app saves the result (queues) in the App Group.
- **Interactivity** (macOS 14+): `Button(intent:)` in the widget, for example "refresh" or "today / tomorrow".
- **Widget sizes**: `systemSmall` (current status + next change), `systemMedium` (24-hour strip), `systemLarge` (today + tomorrow / more than one queue).
- **Notifications**: local `UNUserNotificationCenter`. The app asks for permission at the first start. APNs and a server are not necessary.
- The user sees the app in "System Settings → General → Login Items" (Allow in Background). This is correct and necessary for background work.

### Signing, sandbox, distribution

- App Sandbox (necessary for the widget): `com.apple.security.network.client`, `com.apple.security.application-groups`.
- App Group: `group.<team>.outagewidgets`. An Apple Developer Team is necessary. A free Personal Team is sufficient for local development, but App Groups on macOS work reliably only with a paid account.
- Distribution: Developer ID + notarization (outside the App Store) or the Mac App Store. For internal use: Developer ID.
- Minimum OS version: **macOS 14 Sonoma** (desktop widgets, interactive widgets, AppIntentConfiguration).

### Rejected alternatives

- A separate LaunchAgent helper (`SMAppService.agent`): more complex (a second target, XPC), and no advantage, because the main app is already an agent without UI.
- A server + APNs: unnecessary infrastructure for 32 KB of JSON each 15 min.

## P1. off.energy.mk.ua API

The site is a Vue 2 SPA (`/js/app.js`) with a Laravel backend behind Cloudflare. There is no official documentation. We found the endpoints in `app.js`.

### Endpoints (all GET, JSON, no authorization)

| Endpoint | Response | Size |
|---|---|---|
| `/api/outage-queue/by-type/1` | **GAV** queues (emergency outage schedule): 1–10, 1(Р)–10(Р) | ~2.4 KB |
| `/api/outage-queue/by-type/2` | **SGAV** queues (special emergency schedule): 1–3 | ~0.4 KB |
| `/api/outage-queue/by-type/3` | **GPV** queues (hourly): 1.1, 1.2 … 6.2 | ~1.4 KB |
| `/api/schedule/time-series` | 48 slots of 30 min (`id` 1..48, `start`, `end`) | ~4 KB, static |
| `/api/v2/schedule/active` | Active GPV schedules (by day) with cells | ~32 KB |
| `/api/schedule/active` | v1: the same data, a flat list of cells | ~32 KB |
| `/api/addr/filii` | 20 districts (`idfilial`, `fullname`) | ~3 KB |
| `/api/addr/filii/{idfilial}/ns` | settlements (`idnaspunkt`, `naznaspunkt`) | |
| `/api/addr/ns/{idnaspunkt}/street` | streets (`idstreet`, `nazstreet`); Mykolaiv city: 736 | |
| `/api/addr/street/{idstreet}/dom` | buildings (`iddom`, `nazdom`) | |
| `/api/addr/dom/{iddom}/outage-queue` | the queues of this address: one for GPV, GAV, SGAV | |

Response examples are in [api-samples/](api-samples/).

### Models

**Queue** (`outage-queue`):
```json
{"id":15,"name":"1.2","type_id":3,"enabled":1,"updated_at":"2026-11-29T11:47:10.000000Z","deleted":0}
```
- `type_id`: 1 = GAV, 2 = SGAV, 3 = GPV.
- `enabled: 1`: **the queue has no power now** (current outage). The site uses this field to highlight the current slot and to show the text "power is off at your address".
- The `id` values are not sequential (18 and 23 are missing). Thus, use the `id`, not the index.

**Schedule** (`/api/v2/schedule/active`): an array of days.
```json
{"id":206,"from":"2026-11-28T22:00:00.000000Z","to":"2026-11-29T21:59:00.000000Z",
 "series":[{"time_series_id":15,"outage_queue_id":27,"type":"OFF","updated_at":"..."}]}
```
- `from` / `to` are in UTC. A day is a local Kyiv day (22:00Z = 00:00 EET).
- `series` is **sparse**: it has only the slots with outages. A missing slot means `ENABLE` (power on).
- `type`: `OFF` (scheduled), `SURE_OFF` (current), `PROBABLY_OFF` (possible), `ENABLE`.
- The same slot / queue can occur more than one time. The site gives priority to `SURE_OFF`. If there is no `SURE_OFF`, it uses the last value. The app must do the same.
- If the schedule for tomorrow is published, the array has two days. If there is no schedule, the array is empty (the site shows an empty day for today).
- **The schedule is published again** after each change: the cells get new `id` / `updated_at` values. Thus, find changes by content (`queue × slot × type`), not by `id`.

**Address → queues**: `/api/addr/dom/{iddom}/outage-queue` gives `[{outage: <queue>, outageType: {id, name: "ГПВ"|"ГАВ"|"СГАВ"}}]`. An empty array means "the address is not in the schedules".

Snapshot on 29.11.2026: one day, 174 cells (106 `OFF`, 68 `PROBABLY_OFF`), 12 GPV queues; `enabled=1` in 1.2, 4.2, 5.1, 5.2, 6.2.

### Limits and risks

- **Unofficial API**: no documentation, no versions, no guarantees. `v2` next to v1 shows that the format can change. Necessary: a tolerant decoder (optional fields), show the last saved data after an error, log decoding errors.
- **Caching**: Cloudflare, `cache-control: private, max-age=22`. The data is accurate to approximately 20 s. There is no `ETag`, and the server ignores `If-Modified-Since` (always 200). Thus, we compare the content ourselves (a hash of the normalized schedule).
- **Rate limit**: there are no limit headers. 15 requests in sequence passed without 429 / 403. Our cycle (3–4 requests each 15 min, ~40 KB) gives a very small load. But backoff after 429 / 5xx and a correct `User-Agent` are necessary.
- **Cloudflare**: now there is no JS challenge, and `curl` works. During attacks or peak load, Cloudflare can start a challenge. Then a native client gets HTML instead of JSON. Thus, check `Content-Type` and show "data out of date".
- `robots.txt` permits all. CORS: `*`.
- **No date parameter**: the server ignores `?date=`. There is no history and no schedule for a given date, only the "active" days.
- **The address directory is large** (Mykolaiv: 736 streets, hundreds of buildings on a street). Thus, we load it step by step, only in the settings window. A cache is not necessary.
- **GAV / SGAV** have no hourly timetable. There is only the `enabled` flag (active now or not). The widget shows it as a separate badge.
- Time zone: calculate the slots in `Europe/Kyiv`, not in the local time zone of the Mac. (The site has an error here: it uses the browser time zone.)

### What is a "change" for a notification

For the queues that the user selected:
1. The set of cells for today changed (a cell is added / removed / has a different type).
2. The schedule for tomorrow is available (a new day in the array).
3. `enabled` of a GPV / GAV / SGAV queue changed from 0 to 1 ("power off") or from 1 to 0.
4. (Optional, local) a reminder N min before a scheduled outage. This is a `UNCalendarNotificationTrigger`. The network is not necessary.

No spam: one grouped notification for each cycle, `threadIdentifier` for each queue.

## Next steps (P1)

1. Xcode project: app target (agent) + Widget Extension + Swift Package `OutageKit`; App Group; minimum macOS 14.
2. `OutageKit`: models, API client (`URLSession`, async/await), schedule normalization, diff, tests with the fixtures from `docs/api-samples`.
3. Background loop: `SMAppService` + `NSBackgroundActivityScheduler` + notifications.
4. Settings window: address selection → queues.
5. Small / medium / large widgets with a timeline of 30-min slots.

P2 (alerts.in.ua): an official API with a token (`Authorization: Bearer`) and separate request limits. We research it separately. The architecture above stays the same: one more provider in `OutageKit` and one more widget.

## GAV and SGAV (research on 30.11.2026)

**What they are.** Emergency schedules. NPC "Ukrenergo" gives the command to start them when the power system cannot hold the load and hourly outages (GPV) are not sufficient ([RBC-Ukraine](https://styler.rbc.ua/rus/useful/chim-vidriznyayutsya-planovi-avariyni-ta-1793885724.html), [VOE](https://voe.com.ua/en/news/pro-vydy-hrafikiv-obmezhen-elektropostachannya), [Sud.ua](https://sud.ua/uk/news/ukraine/345525-ukrenergo-mozhet-vvesti-pyat-vidov-grafikov-otklyucheniy-sveta-v-chem-raznitsa)):

| | GAV | SGAV |
|---|---|---|
| When | risk to the integrity of the power system, GPV did not help | critical situation, GPV and GAV are not effective |
| Speed | up to 10–15 min after the command (the sources do not agree) | up to 3 min |
| Volume | ≥ 25 % of the oblast consumption (VOE) | ≥ 50 % (VOE); "two times more than GAV" (Poltavaoblenergo) |
| Timetable | **none**: no start time, no end time | **none** |

During GAV / SGAV, the GPV schedule usually stays in effect. The outages can overlap.

**Mykolaivoblenergo.** GAV queues 1–10 and reserve queues 1(Р)–10(Р). "(Р)" means reserve: these queues give a more equal distribution and include addresses that were not in the emergency schedules before ([Suspilne Mykolaiv](https://suspilne.media/mykolaiv/1233516-rezervni-cergi-na-mikolaivsini-onovili-avarijni-grafiki-vidklucen-svitla/), [0512](https://www.0512.com.ua/news/4064212/mikolaiv-otrimav-onovleni-avarijni-grafiki-vvedeno-rezervni-cergi)). SGAV queues 1–3. The address-to-queue link changes each season (from 1 October). Check it on off.energy.mk.ua or in the PDF `Chergi_GAV.pdf`.

**In the API.** `/api/outage-queue/by-type/1` (GAV) and `/by-type/2` (SGAV): `enabled: 1` means that the schedule is applied to the queue now (the site shows "power off because GAV is applied"). There is no timetable, only the "active now" flag. On 30.11.2026, all emergency queues had `enabled: 0`. Thus, we did not see the active status live.

**In the app.**
- You select the GAV and SGAV queues of your address in the location.
- The widget shows "Emergency outage · GAV 3 · no schedule" instead of the GPV status **only when** the selected queue is active. If not, it shows nothing.
- The app checks the queues of types 1 and 2 each minute (two small requests). It redraws the widget only after a change.

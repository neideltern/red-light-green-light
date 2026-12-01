# Research P2: alerts.in.ua API

Date: 2026-11-29. Sources: the documentation https://devs.alerts.in.ua/ ; the official Python client `alerts_in_ua` 0.4.0 (https://github.com/alerts-ua/alerts-in-ua-py, PyPI), read from the source code; the UID table (Google Sheets, linked from the documentation); our own API requests without a token.

## What we checked ourselves and what we did not check

| Fact | How we checked it |
|---|---|
| Without a token, all endpoints give `401 {"message":"API token required..."}`, JSON, Cloudflare | API request |
| Response formats, limits, caching | documentation + client code (they agree) |
| Hierarchy hromada → raion → oblast | UID table + client code (see below) |
| Does the hromada status show an alert that is declared for the oblast / raion | **not checked** (a token is necessary). Thus, the app checks the full chain, see "Logic" |

## The alert system in Ukraine (on 29.11.2026)

- **Raion level.** From the end of 2025, alerts are declared for raions, not for the full oblast. This was first tested in 13 regions, then in all oblasts except Donetsk and Luhansk ([RBC-Ukraine](https://www.rbc.ua/rus/news/ukrayini-povitryani-trivogi-budut-ogoloshuvati-1765796243.html)). A military administration can also declare an alert for one hromada. alerts.in.ua shows alerts down to the hromada level ([Proslav](https://proslav.info/povitryana-tryvoga/)).
- **Levels.** Cabinet of Ministers resolution No. 1092 of 04.09.2026 (changed by No. 1128 of 15.09.2026) divides the "Air raid alert" signal into two levels ([Kyiv Smart City](https://kyivsmartcity.com/rivni-povitrianoi-tryvohy/), [ArmyInform](https://armyinform.com.ua/2026/09/02/zhovtyj-i-chervonyj-rivni-v-ukrayini-zminyat-systemu-opovishhennya-pro-povitryani-zagrozy/), [ZAXID.NET](https://zaxid.net/v_ukrayini_zaprovadyat_dva_rivni_zagrozi_pid_chas_povitryanih_trivog_n1644882)):
  - **yellow**: drone threat; the "Attention all" siren for 30 s + a voice message; declared separately for each raion;
  - **red**: missile, missile-and-drone or massive drone threat; a siren for 1 min + voice.
  - The two levels are an "Air raid alert", not a warning.
  - Each week, the General Staff and the Air Force set the level criteria together with the government, the Ministry of Defence, the Ministry of Internal Affairs and the State Emergency Service.
  - All clear: only a voice message, no siren.
- During the research, the resolution text on zakon.rada.gov.ua did not open (HTTP 500). Thus, the facts come from the secondary sources above. These sources agree.

### Implementation check (29.11.2026)

| System requirement | Implementation | Result |
|---|---|---|
| An alert is declared for an oblast, raion or hromada | City status = active alerts for the hromada, its raion or its oblast | correct |
| Kyiv, Kharkiv, Zaporizhzhia: city alerts are declared separately | Before: the chain "city → raion → oblast" for all cities. Kharkiv and Zaporizhzhia "saw" the oblast alert | **fixed**: for locations with the note "declared separately", only the city itself applies (`AlertLocations.alertScope`) |
| The yellow level is an air raid alert | Before: "Threat (yellow level)" | **fixed**: "Air raid alert · yellow level" |
| The level can change during an alert (`alert_level_history`) | The status is calculated again at each poll | correct |
| All clear | `finished_at != null`, or the alert is not in `active.json` | correct |
| Other types (`artillery_shelling`, `urban_fights` and others) | Not shown: the widget is only about air raid alerts | known limit, intentional |
| An alert without `alert_level` or with an unknown value | Read as yellow | product owner decision |

## Authorization and errors

- Base URL: `https://api.alerts.in.ua`. Token: the header `Authorization: Bearer <token>` or `?token=`. To get a token, use the form https://alerts.in.ua/api-request (they send it by email).
- Documentation: the token is secret. Do not put it into code that users get (for public services, use a proxy on your server). Our app is personal: the user enters the token, and the app keeps it in the Keychain.
- Errors: `401`: no token, an incorrect token or a revoked token; `403`: the IP is blocked or the API is not available in the country; `429`: the limit is exceeded.
- Disclaimer: "Do not use the API for critical infrastructure". Updates can be late.

## Limits and caching

- Soft limit: 8–10 requests per minute from one IP. Hard limit: 12 per minute. Systematic violations block the IP and the token. An "abnormal number of requests each day" blocks the token.
- History (`/v1/regions/{uid}/alerts/{period}.json`): a separate limit of 2 per minute, not for real time.
- All endpoints support `If-Modified-Since` / `Last-Modified` → `304`. The app must use this.
- The documentation gives no recommended poll interval. We poll each 60 s (1 request per minute, with `If-Modified-Since`).

## Endpoints

| Endpoint | Response |
|---|---|
| `GET /v1/alerts/active.json` | `{"alerts":[Alert]}`: all active alerts / threats with the start time, level and threats |
| `GET /v2/iot/active_air_raid_alerts.json` | a string, position = UID: `N` none, `R` red, `Y` yellow, `P` partial, space: the UID does not exist |
| `GET /v2/iot/active_air_raid_alerts/{uid}.json` | one character `R`/`Y`/`P`/`N` |
| `GET /v2/iot/active_air_raid_alerts_by_oblast.json` | 27 characters in a fixed order of oblasts (index ≠ UID) |
| `GET /v1/iot/...` | the same, but `A` instead of `R`/`Y` |
| `GET /v1/regions/{uid}/alerts/month_ago.json` | history (limit 2 per minute) |

"v2" applies only to the IoT endpoints: they show the red and yellow levels separately. There is no `v3`.

### Alert model (`active.json`)

`id`, `location_title`, `location_title_en`, `location_type` (`oblast` | `raion` | `city` | `hromada` | `unknown`), `location_uid` (string), `location_oblast`, `location_oblast_uid`, `location_raion`, `started_at`, `finished_at` (null for active alerts), `updated_at`, `alert_type` (`air_raid` | `artillery_shelling` | `urban_fights` | `chemical` | `nuclear`), `alert_level` (`red` | `yellow`), `notes`, `threats[]`.

`threats[]`: `threat_type` (`tactic_aircraft_activity`, `strategic_aircraft_activity`, `mig31k_departure`, `ballistic_missiles`, `cruise_missiles`, `unspecified_missiles`, `drones`, `guided_aerial_bombs`, `air_defense`, `unknown`), `level`, `started_at`, `source_message` (optional). The client also has `country` and `calculated` (not in the documentation).

## Locations

- There is **no** endpoint for the location list and no search by coordinates.
- The full UID list is a Google Sheet from the documentation: 1 620 rows (25 oblasts, 2 cities with special status, 126 raions, 1 469 hromadas). There is no "parent" column. Only the row order gives the hierarchy.
- The row order has one or more errors: "Autonomous Republic of Crimea" (29) is in the middle of the Volyn oblast. Thus, the Volyn raions would go into Crimea. Our solution: raion → oblast comes from the official client (it has an explicit table of oblasts and raions). Hromada → raion comes from the row order of the table (all hromadas have a raion).
- An error in the documentation: a code example says "`[124]` // Alert in Kharkiv", but in the table and in the client, 124 is the Kharkiv raion. Kharkiv city is 1293.
- For some cities, alerts are declared separately from the oblast (the table has a note for Kharkiv 1293 and Zaporizhzhia 564). For Mykolaiv: hromada 926 "м. Миколаїв та Миколаївська ТГ" → raion 98 → oblast 17.

### Logic: "is there an alert in my city"

An alert can be declared for a hromada, a raion or the full oblast. Thus, the city status = the highest level of the active `air_raid` alerts for each UID in the chain "hromada → raion → oblast" (from `active.json`). This is correct also if the API does not copy the oblast alert to the hromadas. Exception: cities with separate alerts (in the table: Kyiv 31, Zaporizhzhia 564, Kharkiv 1293). For them, only the city itself applies.

### Geolocation

The API has no search by coordinates. The app finds the place with CoreLocation + `CLGeocoder` (Ukrainian locale). Then it finds the match in the UID table: the oblast by name, then the hromada "м. <city> та …". If there is no hromada, the raion by name. The app shows the result to the user. The user can change it manually.

## Checked with real data (29.11.2026, user token)

| Item | Result |
|---|---|
| `location_oblast_uid` | comes as a **number** (`17`), but the documentation example shows a string (`"16"`). Because of this, the response parsing failed. Now the identifiers can be strings or numbers |
| City alerts | The API declares separate alerts for cities with `location_type: "city"` and UIDs that are **not in the documentation table**: "м. Миколаїв" = 5926, "м. Очаків" = 5931, thus 5000 + the UID of the hromada "м. X та … громада". The app matches these alerts to the hromada (`AlertLocations.tableUID`). Without this, the app would miss an alert that is declared for the city itself |
| `/v1/regions/17/alerts/month_ago.json` (Mykolaiv oblast) | 964 alerts from 29.10: 924 for raions, 37 for hromadas, 3 for cities, **none for the oblast**. All have `alert_level_history`. Thus, the history for the oblast UID has the alerts of raions, hromadas and cities |
| UID 926 | API: "Миколаївська територіальна громада"; table: "м. Миколаїв та Миколаївська територіальна громада" |

## Statistics (large widgets)

| Value | Source | Reliability |
|---|---|---|
| Outages: no power / power on / longest | The day schedule (48 slots × 30 min): no power = OFF and SURE_OFF; power on = ENABLE and PROBABLY_OFF | Exactly the **planned** schedule. The site does not give the real outages |
| Alerts: time, count, longest | The `month_ago` history for the oblast (with `alert_level_history`) + the current alert from `active.json` | Does not depend on the Mac uptime: the data comes from the server. Updates each 15 min and after the all clear. Between updates, the status check adds the current alert |

- Alerts that overlap in time (for example, a raion and a hromada at the same time) count as one alert. The color is the highest level that the alert had. Yellow time counts only when there was no red level.
- Limit: a history request uses one of the slots of one minute (each 15 min). Thus, the total is a maximum of one request each minute. The cost: each 15 min, the status check is one minute late.
- The App Group (`air-alert-histories.json`) keeps only 8 days of segments for each location city.

## Alert widget and notifications

| Item | How the app finds it |
|---|---|
| Start time, length | `started_at` of the earliest active alert in the alert area of the location. SwiftUI calculates the length (`Text(.relative)`) |
| All clear | The alert is not in `active.json` for the alert area. The all-clear time is the time when the app found this (accuracy: one minute; `active.json` has no ended alerts, and the history is limited to 2 requests per minute and is not real time) |
| "Possible" alert | There is no alert in the location, but there is an active alert in a different part of the same oblast (raion, hromada, city with separate alerts). For Kyiv: the Kyiv oblast |
| Notifications | Alert (yellow / red level separately), level increase yellow → red, all clear (with the length), possible alert. You turn on each type separately. Red → yellow and a city change give no notifications. The first check after the start gives no events |

The event logic is `AirAlertEvents.diff` in OutageKit. Tests cover it.

## Decisions for the app

- The user enters the token in the app window (a hidden field). The app keeps it in the Keychain and does not give it to the widget.
- The app polls `active.json` each 60 s with `If-Modified-Since`. It calculates the status of each location city and writes it to the App Group. The widget only reads the status and redraws when it changes.
- The UID list and the hierarchy are in the app (`alert-locations.json`, generated from the table + the client).

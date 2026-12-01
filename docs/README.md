# Documentation

| File | Content |
|---|---|
| [research-p0-p1.md](research-p0-p1.md) | Technology (WidgetKit, background updates), the off.energy.mk.ua API: queues, schedules, GAV / SGAV |
| [research-p2-alerts.md](research-p2-alerts.md) | The alerts.in.ua API: endpoints, limits, locations, checks with real data |
| [research-national-outage-apis.md](research-national-outage-apis.md) | National outage APIs: options and limits. Why the app supports only the Mykolaiv oblast |
| [notifications.md](notifications.md) | The notifications that the app sends: when and with which text; locations and settings |
| [widget-design-guidelines.md](widget-design-guidelines.md) | Apple guidelines for widgets and how they apply to this project |
| [api-samples/](api-samples/) | Response snapshots from off.energy.mk.ua (the same files are the test fixtures) |
| `medium-widget-render*.png` | Renders of the medium outage widget, to compare with Figma |

## Glossary

| Term | Meaning |
|---|---|
| GPV (ГПВ) | Hourly outage schedule. The power company publishes it in advance, in 30-min slots. |
| GAV (ГАВ) | Emergency outage schedule. It starts on command, without a timetable. |
| SGAV (СГАВ) | Special emergency outage schedule. It starts faster and covers more consumers than GAV. |
| Queue / group | A set of addresses with the same schedule, for example GPV 3.1. |
| Oblast, raion, hromada | Administrative units of Ukraine: region, district, community. |
| Location | A user setting in the app: city, queues and notifications. A widget shows one location. |

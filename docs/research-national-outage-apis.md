# Research: national outage schedule APIs

Date: 2026-12-01. Question: is there one API that gives the outage schedules for all cities of Ukraine?

## Result

There is no free official API for all of Ukraine. The Ministry of Energy, the Ministry of Digital Transformation ("Diia") and data.gov.ua do not publish one. Each distribution operator (oblenergo, DTEK) publishes its own schedules on its site, in Telegram or in a bot.

For the Mykolaiv oblast, all sources get the data from Mykolaivoblenergo (its site off.energy.mk.ua or its Telegram channel). Thus, a different source cannot be more accurate than off.energy.mk.ua. It can only be later or have errors.

**Decision:** the app uses only off.energy.mk.ua. The outage schedules work only for the Mykolaiv oblast. For a city in a different oblast, the app turns off the schedule notifications and tells that the schedules do not work for this oblast. The air raid alerts work for all of Ukraine.

## Options

| Option | One API for all of Ukraine | Mykolaiv | Limits |
|---|---|---|---|
| [alerts.energy](https://alerts.energy/developers) | Yes: one REST API, schedules by the KATOTTG code of a hromada, archive and changes | Yes | Only with a paid subscription and an API key. The key has a shared quota for the account. Some methods have a limit of 2 requests per minute. An independent service, not an operator. The documentation pages block automated reading: we saw the terms only in search results ([terms](https://alerts.energy/terms)). |
| [SvitloUA (NeToR-YT)](https://github.com/NeToR-YT/API-queues-of-lights-off-in-areas) | Yes by format: one API for 23 oblasts, from the Telegram channels of the operators | Yes, channel `mk_energy_ua` (not checked if it is the official channel) | No public server, only code (MIT). You must run it yourself: a server, MongoDB, your own Telegram account and API keys. Update each 15 min. The project changes its backend now. |
| [ukraine-energy-monitor](https://github.com/fastiuk/ukraine-energy-monitor) | No: a Python library that reads each operator separately | Yes, from off.energy.mk.ua (the same source as the app) | Not an API. Useful as a reference: it monitors the status of each source. |
| [Svitlobot timetables](https://github.com/Svitlobot-official/timetables), [OE_OUTAGE_DATA](https://github.com/yaroslav2901/OE_OUTAGE_DATA) | Partly: open JSON files | No | No data for the Mykolaiv oblast. |
| alerts.org.ua, svitlomap.com.ua, budesvitlo.com.ua, grafiky-svitla.com.ua, miyinvertor.com.ua, svitlo.live | No | — | We found no public API, only sites. Do not read their pages without permission. |
| YASNO (DTEK) | No | No | Only Kyiv and Dnipro. |
| Mykolaivoblenergo Excel files on [energy.mk.ua](https://www.energy.mk.ua/basic_news/grafik-pogodynnyh-vidklyuchen/) | No | Yes (official) | One file for each queue, no update schedule. Probably the base schedule, not the current one. |

## When to look at this again

- If the app must support other oblasts: alerts.energy is the only single API. It needs a paid key. Keep the key in the Keychain, as the alerts.in.ua token.
- None of the sources gives the real power status, only the schedule.

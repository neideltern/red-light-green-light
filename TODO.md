# TODO

When you complete a task, mark it `[x]` and add it to [CHANGELOG.md](CHANGELOG.md). A task that is not complete but has progress stays `[ ]` with a **Partly done** note.

## General
- [ ] Support the glass and tinted widget themes (accented / vibrant rendering modes on the desktop).

## Alerts
- [ ] Update all alert widgets (small, medium, large) to the Figma design "Air alert · Medium · v2".
- [ ] Review the notifications and their texts.

## Outages
- [x] Test the national outage APIs. Compare their data accuracy for Mykolaiv with off.energy.mk.ua. Result: no free national API; the app supports only the Mykolaiv oblast ([research](docs/research-national-outage-apis.md)).
- [ ] Review the notification system.
- [ ] Update the small and large widgets.
- [ ] Review the design of the medium widget.

## Layout
- [ ] Update the layout of the app menu. **Partly done:** new window with location tiles, location overview, Edit mode, one form for new and existing locations. Check the rest of the menu.

## Bugs
- [x] The app opens a window when the system starts. It must start in the background without a window.
- [ ] The UI breaks when you change the time format. **Partly done:** a settings change now builds only the detail again, and the time format is a menu. Not checked that the bug is gone.
- [x] The app still shows the old app name.
- [ ] Some static texts are only in Ukrainian and have no English localization: widget gallery names and descriptions, "Edit Widget" parameter titles, Debug test scenario names.

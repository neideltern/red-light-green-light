# Widget design: Apple guidelines and references

Collected on 29.11.2026. Main source: Apple Human Interface Guidelines, page Widgets (changes from 13.10.2026).

## Apple sources

| Item | Link |
|---|---|
| HIG: Widgets | https://developer.apple.com/design/human-interface-guidelines/widgets |
| HIG: Layout | https://developer.apple.com/design/human-interface-guidelines/layout |
| WWDC20 · Design great widgets (basic principles) | https://developer.apple.com/videos/play/wwdc2020/10103 |
| WWDC21 · Principles of great widgets | https://developer.apple.com/videos/play/wwdc2021/10048 |
| WWDC23 · Bring widgets to new places (Mac desktop: content margins, removable background, vibrant rendering) | https://developer.apple.com/videos/play/wwdc2023/10027 |
| WWDC23 · Bring widgets to life (interactivity, animations) | https://developer.apple.com/videos/play/wwdc2023/10028 |
| WWDC25 · What's new in widgets (Liquid Glass, accented rendering) | https://developer.apple.com/videos/play/wwdc2025/278 |
| WWDC26 · WidgetKit foundations | https://developer.apple.com/videos/play/wwdc2026/277 |
| Apple Design Resources (Figma / Sketch kits, includes macOS 27) | https://developer.apple.com/design/resources/ |
| WidgetKit: Optimizing for accented rendering and Liquid Glass | https://developer.apple.com/documentation/widgetkit |

## Main rules (HIG) and what they mean for us

### Mac
- Sizes: small, medium, large, extra large, on the desktop and in Notification Center. The macOS HIG does not give exact sizes in points.
- Rendering modes on the Mac: **full color** (desktop and Notification Center) and **vibrant** (desktop, when the widget goes into the wallpaper). Vibrant mode removes the color from text, images and gauges.
- On the Mac desktop, the margins are smaller than the standard 16 pt.

### Content
- One simple idea that is related to the main task of the app. Dynamic data that changes during the day. For us: "power on / power off, until what time, what is next".
- Do not overload the widget and do not make it empty. Larger sizes add layers of data. They do not stretch the small size.
- A logo, if necessary, is small and in the top-right corner. Do not repeat the app icon.

### Margins, shapes
- The standard margin is 16 pt. For grouped content, 11 pt is permitted.
- Make the inner shapes agree with the widget corners with `ContainerRelativeShape`.

### Typography
- System font, text styles, SF Symbols. **Text must be 11 pt or larger.** Do not rasterize text.

### Color
- Color supports the content. It does not compete with it.
- **Do not show a meaning only with color.** Also show it with text or an icon.
- Support the light and dark themes (semantic colors or variants in the asset catalog).

### Updates
- Widgets update periodically, not in real time. If the data can be out of date, show the time of the last update.
- For dates and times that change (timers such as "in 40 min"), let the system calculate them (`Text(date, style: .relative/.timer)`). Do not make the timeline again.
- The data update animation is 2 s or less.

### Placeholders
- Show realistic data. During loading, show semi-transparent shapes: rectangles instead of text lines, circles / squares instead of glyphs.

### Interactivity
- A click opens the app (a deep link to the correct place). Buttons and toggles are only for simple, applicable actions. Do not make an "app in a widget".

## What we must change in our widget

1. **The slot strip shows the status only with color** (green / red / orange). In vibrant mode on the desktop, the colors go away, and the strip has one color. Use shape or fill to show the difference: for example, outage = solid fill, possible = hatching or half height, power on = outline.
2. **The hour labels on the strip are 8 pt**: less than the minimum of 11 pt. Use fewer labels (0, 12, 24) and make them 11 pt.
3. **"until 16:30"**: add a relative time that the system updates: `Text(end, style: .relative)` → "1 h 20 min more".
4. **Margins**: check them on the desktop (smaller margins). Do not turn off the system content margins.
5. **Placeholder**: now `placeholder` shows sample data. This agrees with the HIG. For loading, add `.redacted(reason: .placeholder)`.
6. **Dark / light theme**: put the status colors in the asset catalog with variants for the two themes.

## References

### Apple system widgets (the best reference for the Mac)
- **Weather**: a large main value + an hourly scale. This is similar to our "current status + day strip".
- **Calendar**: "today / tomorrow" in medium. This is similar to our large widget with two days.
- **Batteries**: compact display of more than one status, with icons and labels, not only color.
- **Stocks**: an example of a configurable widget (symbol selection ↔ queue selection).

Where to look: right-click the desktop → "Edit Widgets" (gallery), and Apple Design Resources (Figma / Sketch kit for macOS 27).

### Ukrainian apps about outages
- [dev.ua: 10 apps and widgets for power outages](https://dev.ua/en/news/vaibkodynh-proty-blekautiv-10-korysnykh-dodatkiv-i-vidzhetiv-iaki-ukrainski-aitivtsi-stvoryly-dlia-vykorystannia-pry-vidkliuchenniakh-svitla-1794391841): includes an Apple Watch widget with the power schedule on the watch face.
- [Power Off](https://apps.apple.com/ua/app/id6553996324): iOS / Mac / Apple Watch.
- [Nizhyn onLine](https://apps.apple.com/app/id1612308019): Chernihivoblenergo schedules with notifications about changes.
- [Ukrenergo](https://apps.apple.com/ua/app/id6695740675): the official app.
- [Air alert map widget](https://apps.apple.com/ua/app/id6470827310): a reference for P2 (alerts).

# TV Remote

A remote control for Smart TVs, for Android and iOS, built with Flutter. The
phone talks straight to the TV over your home Wi-Fi: no account, no cloud, no
extra hardware.

Free and open source under the [MIT License](LICENSE). Contributions are
welcome, especially test results from LG, Android TV and VIDAA owners: see
[CONTRIBUTING.md](CONTRIBUTING.md).

## Supported TVs

| TV | Status | Pairing |
| --- | --- | --- |
| Samsung Smart TVs (Tizen, 2016 and later) | Supported, tested | Press Allow on the TV |
| Google TV and Android TV | Built, not yet tested on a TV | Type the 6-character code shown on the TV |
| LG Smart TVs (webOS) | Built, not yet tested on a TV | Accept the prompt on the TV |
| Hisense and other VIDAA TVs | Built; newer models need a certificate you import | Type the 4-digit code shown on the TV |

The phone and the TV must be on the same Wi-Fi network. New connection finds
TVs of every brand above and labels each with its brand.

**VIDAA certificate**: newer VIDAA TVs only accept phones that present the
client certificate Hisense's own app uses. This app doesn't include it. If you
have the certificate and key files (PEM), open the connection sheet and tap
Import certificate; they stay on your phone. Older VIDAA TVs connect without
one.

## Features

The features below work on every brand, with these differences: Android TV
can't list its apps over its remote protocol, so the app shows common apps;
Search YouTube is Samsung only; switching the TV on needs the TV's network
address, which the app learns from Samsung and LG TVs.

- **Remote on one screen**: volume and channel pills (hold to repeat), power,
  source, mute, Back and Home, and a ring D-pad with OK. You can switch to a
  touchpad (swipe to move, tap for OK).
- **Media keys**: rewind, play, pause and fast-forward for Netflix, YouTube
  and other video apps.
- **Apps**: shortcuts to Netflix, YouTube and Prime Video (drawn logos), plus
  every app installed on the TV in an all-apps sheet.
- **Numbers and colour keys** (1 2 3 button), and **More**: Keyboard, Apps,
  Menu, Guide, Info (about the app) and Tools.
- **Keyboard**: types into the TV's own text boxes (web browser, Samsung
  search). YouTube and Netflix draw their own on-screen keyboard, which phone
  typing can't reach, so **Search YouTube** opens YouTube on the TV with the
  results for your text instead.
- **Tools**: theme (Midnight, Black, Slate), accent colour, vibrate on tap,
  the TV's own Tools menu, and Share this app.
- **Share this app** (Tools, or the Info screen): on Android it sends the
  installed app itself as an APK through the share sheet (Nearby Share,
  Bluetooth, WhatsApp, email), so the other person can install it without a
  store; they may need to allow installing apps from that source. On iOS it
  shares the project link.
- **Switches the TV on by itself**: if the TV is asleep when you open the
  app, tap Reconnect or press Power, the app wakes it over the network and
  connects. It never switches the TV back on by itself after the TV goes off.
- **Connection**: the TV name and status sit at the top left. Tap them for
  the connection sheet: Reconnect, New connection
  (scans the Wi-Fi and lists the TVs found) and Reset TV connections. The
  sheet opens by itself on first setup and when a connection fails.
- **Reconnects** for about 1.5 minutes if the TV drops the connection.

## How it talks to the TV

**Finding TVs**: reads the phone's Wi-Fi subnet and checks each address,
without triggering any pairing popup:
Samsung answers `http://IP:8001/api/v2/` with its name, model and MAC;
LG answers an SSDP search for `webos-second-screen` and listens on port 3001
or 3000; Android TV listens on ports 6466 and 6467 (name from the Cast
service on 8008); VIDAA listens on port 36669.

### Samsung

- **Pairing**: opens the remote-control WebSocket. TVs that report
  `TokenAuthSupport` (2018+) are tried on `wss://IP:8002` first, then
  `ws://IP:8001`. The TV's self-signed certificate is accepted for the TV's
  IP only. Press **Allow** on the TV's popup; the token it sends back is
  saved on the phone, so later connections skip the popup.
- **Apps**: listed with `ed.installedApp.get`, or by checking known app IDs
  at `GET /api/v2/applications/{id}` when the TV doesn't answer; opened with
  `ed.apps.launch` or `POST /api/v2/applications/{id}`.
- **YouTube search**: closes YouTube if it's open (YouTube only reads launch
  text on a fresh start), then opens it with an `ed.apps.launch` deep link
  whose `metaTag` is `launch=search&q=...`. If the TV doesn't confirm, it
  falls back to DIAL (`POST http://IP:8080/ws/apps/YouTube` with an
  `Origin: https://www.youtube.com` header).
- **Switching on**: Wake-on-LAN magic packet to the TV's MAC, sent when the
  saved TV doesn't answer. Needs
  Settings → General → Network → Expert Settings → Power On with Mobile
  enabled on the TV.

### LG (webOS)

- SSAP over `wss://IP:3001` (or `ws://IP:3000` on older sets). The app
  registers with LG's signed pairing manifest; accept the prompt on the TV and
  the client key it returns is saved.
- Buttons go over the pointer-input socket the TV hands out; apps, text,
  volume and power off use SSAP requests.
- Switching on needs Settings → General → Devices → TV Management → Turn on via
  Wi-Fi (Mobile TV On on some models).

### Google TV / Android TV

- The Android TV Remote protocol v2 (the one Google's own remote app uses).
  The app makes its own certificate, pairs over TLS on port 6467 (you type the
  code the TV shows), then sends keys, text and app links on port 6466.
- Apps open with `market://launch?id=...` links.

### Hisense / VIDAA

- MQTT over TLS on port 36669. The client id, username and password follow the
  community's analysis of the VIDAA app; the first connection shows a 4-digit
  code on the TV, after which the TV issues an access token.
- Newer models reject phones without a client certificate: import one in the
  connection sheet (see above).

## Run it

```bash
flutter pub get
flutter run                 # phone connected by USB with USB debugging on
flutter build apk --release # APK at build/app/outputs/flutter-apk/app-release.apk
```

The phone and the TV must be on the same Wi-Fi network.

## Layout

```
lib/
├── main.dart                 # app, theme; the remote is the home page
├── models.dart               # TvDevice, SavedTv, TvKey codes, TvApp
├── services/
│   ├── tv_remote.dart        # picks the remote for the TV's brand
│   ├── brand_remote.dart     # what every brand's remote does; Wake-on-LAN
│   ├── samsung_remote.dart   # Samsung: WebSocket, token pairing
│   ├── lg_remote.dart        # LG webOS: SSAP + pointer socket
│   ├── android_tv_remote.dart# Google/Android TV: remote protocol v2
│   ├── vidaa_remote.dart     # Hisense VIDAA: MQTT
│   ├── tv_scanner.dart       # finds TVs of every brand
│   ├── wake_on_lan.dart      # magic packet
│   ├── app_share.dart        # Share this app (APK on Android, link on iOS)
│   ├── storage.dart          # saved TV and VIDAA certificate in shared_preferences (not encrypted)
│   └── app_settings.dart     # theme, accent, vibration
├── screens/
│   ├── remote_screen.dart    # the remote, number pad and More sheets
│   ├── connect_screen.dart   # connection sheet
│   ├── apps_tab.dart         # all-apps grid
│   ├── keyboard_tab.dart     # typing sheet
│   ├── tools_sheet.dart      # Tools
│   └── about_screen.dart     # Info / About
└── widgets/
    ├── remote_controls.dart  # colours, round keys, pills, touchpad
    ├── dpad.dart             # ring D-pad
    └── app_logos.dart        # Netflix, YouTube, Prime Video marks
```

## Troubleshooting

- **Samsung refuses and no popup appears**: on the TV open Settings → General →
  External Device Manager → Device Connection Manager. Set Access
  Notification to Always and remove the phone from Device List. If that does
  not help, unplug the TV for a minute.
- **Start over**: open the connection sheet and tap Reset TV connections.
- Material comes from `package:material_ui` (Flutter 3.47+ moved it out of
  `package:flutter/material.dart`).

## Contributing

Bug reports, TV test results and pull requests are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md) for how to test on your TV, what to include
in a report, and how to add a TV brand.

## Credits

The protocols for the other brands come from the work of these open-source
projects and write-ups:

- LG webOS: [PyWebOSTV](https://github.com/supersaiyanmode/PyWebOSTV)
- Google TV / Android TV:
  [androidtvremote2](https://github.com/tronikos/androidtvremote2)
- Hisense VIDAA:
  [hisense_vidaa (brad5505)](https://github.com/brad5505/hisense_vidaa),
  [hisense_vidaa (stevene1919)](https://github.com/stevene1919/hisense_vidaa),
  [vidaa-remote](https://github.com/Svonja06/vidaa-remote),
  [ha-vidaa-tv](https://github.com/tombabolewski/ha-vidaa-tv),
  [pyvidaa](https://github.com/warrenrees/pyvidaa) and
  [mqtt-hisensetv](https://github.com/Krazy998/mqtt-hisensetv)

This project is not affiliated with or endorsed by Samsung, LG, Google or
Hisense. Their names are used only to say which TVs the app works with.

## License

[MIT](LICENSE) © 2026 Caleb Nkunze

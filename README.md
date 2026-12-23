# TV Remote

A remote control for Smart TVs, for Android and iOS, built with Flutter. The
phone talks straight to the TV over your home Wi-Fi: no account, no cloud, no
extra hardware.

## Supported TVs

| TV | Status |
| --- | --- |
| Samsung Smart TVs (Tizen, 2016 and later) | Supported |
| Google TV and Android TV | Planned |
| LG Smart TVs (webOS) | Planned |
| Hisense and other VIDAA TVs | Planned |

The phone and the TV must be on the same Wi-Fi network.

## Features

The features below are for Samsung TVs, the brand supported today.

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
  typing can't reach.
- **Tools**: theme (Midnight, Black, Slate), accent colour, vibrate on tap,
  and the TV's own Tools menu.
- **Connection**: the TV name and status sit at the top left. Tap them for
  the connection sheet: Reconnect, Turn on TV (Wake-on-LAN), New connection
  (scans the Wi-Fi and lists the TVs found) and Reset TV connections. The
  sheet opens by itself on first setup and when a connection fails.
- **Reconnects** for about 1.5 minutes if the TV drops the connection.

## How it talks to the TV

- **Finding TVs**: reads the phone's Wi-Fi subnet and asks each address for
  `http://IP:8001/api/v2/`. That endpoint answers with the TV's name, model
  and MAC address and does not trigger a pairing popup.
- **Pairing**: opens the remote-control WebSocket. TVs that report
  `TokenAuthSupport` (2018+) are tried on `wss://IP:8002` first, then
  `ws://IP:8001`. The TV's self-signed certificate is accepted for the TV's
  IP only. Press **Allow** on the TV's popup; the token it sends back is
  saved on the phone, so later connections skip the popup.
- **Apps**: listed with `ed.installedApp.get`, or by checking known app IDs
  at `GET /api/v2/applications/{id}` when the TV doesn't answer; opened with
  `ed.apps.launch` or `POST /api/v2/applications/{id}`.
- **Turn on TV**: Wake-on-LAN magic packet to the TV's MAC. Needs
  Settings → General → Network → Expert Settings → Power On with Mobile
  enabled on the TV.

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
│   ├── samsung_remote.dart   # pairing, ports, reconnect, keys, apps, text
│   ├── tv_scanner.dart       # subnet detection + /api/v2/ probe
│   ├── wake_on_lan.dart      # magic packet
│   ├── storage.dart          # saved TV in shared_preferences (not encrypted)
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

- **TV refuses and no popup appears**: on the TV open Settings → General →
  External Device Manager → Device Connection Manager. Set Access
  Notification to Always and remove the phone from Device List. If that does
  not help, unplug the TV for a minute.
- **Start over**: open the connection sheet and tap Reset TV connections.
- Material comes from `package:material_ui` (Flutter 3.47+ moved it out of
  `package:flutter/material.dart`).

<p align="center"><img src="docs/icon.png" width="128" height="128" alt="Tesla Status app icon: a car inside a green charge ring"></p>

<h1 align="center">Tesla Status</h1>

Your Tesla's battery, charging, climate, location and doors at a glance, with controls for lock, climate, charging, trunks and more. It comes in three forms that work the same way:

- a **Mac menu bar app** (macOS 14 or later, Apple silicon)
- a **Windows tray app** (Windows 10 or 11)
- a **KDE Plasma 6 widget** for Linux, for the panel or the desktop

<table>
<tr>
<th>Mac</th>
<th>Windows</th>
<th>Linux (KDE Plasma)</th>
</tr>
<tr>
<td><img src="docs/screenshots/macos-overview.png" alt="The Mac app's panel, Overview tab: battery ring, charging details, car picture and controls"></td>
<td><img src="docs/screenshots/windows-overview.png" alt="The Windows app's panel, Overview tab: battery ring, charging details, car picture and controls"></td>
<td><img src="docs/screenshots/overview.png" alt="The Plasma widget, Overview tab: battery ring, charging details, car picture and controls"></td>
</tr>
<tr>
<td><img src="docs/screenshots/macos-overview-asleep.png" alt="The Mac app's panel with the car asleep: the Wake button shows next to Settings"></td>
<td><img src="docs/screenshots/windows-overview-asleep.png" alt="The Windows app's panel with the car asleep: the Wake button shows next to Settings"></td>
<td><img src="docs/screenshots/overview-asleep.png" alt="The Plasma widget with the car asleep: the Wake button shows next to Settings"></td>
</tr>
</table>

*Bottom row: while the car is asleep, a **Wake** button appears next to Settings. It's hidden while the car is online.*

It can get its data from any of these sources:

| Source | What you need | Controls | Battery history | Schedules |
|---|---|---|---|---|
| **Home Assistant** | Home Assistant with the **Tesla Fleet**, **Teslemetry** or **Tessie** integration, plus a long-lived access token | ✅ | From Home Assistant | Run as HA automations |
| **Tessie** *(experimental)* | A Tessie subscription and API token | ✅ | Recorded by the app | The car's own schedules |
| **Teslemetry** *(experimental)* | A Teslemetry subscription and API token | ✅ (needs Teslemetry's virtual key on the car) | Recorded by the app | The car's own schedules |

> The Tessie and Teslemetry sources were written from their API documentation and haven't been tested against a real account yet. Bug reports are welcome.

## Features

- **Menu bar, tray or panel icon:** the charge percentage or range. It turns into a warning when something needs attention.
- **Overview tab:**
  - charge level and range
  - charging power, rate, energy added and estimated cost
  - a charge limit slider
  - navigation ETA
  - tire pressures
  - a picture of your car
- **Climate tab:**
  - on/off and target temperature
  - Keep / Dog / Camp modes
  - seat and steering wheel heaters
  - defrost
- **Schedule tab:**
  - charging windows: start and/or stop times on chosen days
  - departure times: the cabin is warm or cool by a set time
  - add, edit, switch on/off and delete schedules, much like the Tesla app
- **History tab:** a battery graph with charging sessions marked.
- **Map tab:** where the car is, with the street name.
- **Controls:** lock/unlock, frunk, trunk, charge port, sentry, flash lights, wake and HomeLink (shown when the car is near home). Unlock, wake and the garage need a second click to confirm.
- **Notifications:**
  - charging finished or stopped early
  - car left unlocked or open while away
  - hot cabin, with a "cool it down" button
- **When the car is asleep:** the last known values are shown and marked as stale instead of going blank.
- **Light and dark (Mac and Windows):** the sun/moon button next to Settings switches between them. Until you click it, the panel follows your system's setting; Settings can put it back. The Linux widget follows the Plasma theme.
- **About:** the info button in the footer shows the version and who made it, with links to GitHub and LinkedIn.

### Mac

<table>
<tr>
<td width="50%"><img src="docs/screenshots/macos-climate.png" alt="Mac app, Climate tab"></td>
<td width="50%"><img src="docs/screenshots/macos-schedule.png" alt="Mac app, Schedule tab"></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/macos-history.png" alt="Mac app, History tab"></td>
<td width="50%"><img src="docs/screenshots/macos-map.png" alt="Mac app, Map tab"></td>
</tr>
</table>

### Windows

<table>
<tr>
<td width="50%"><img src="docs/screenshots/windows-climate.png" alt="Windows app, Climate tab"></td>
<td width="50%"><img src="docs/screenshots/windows-schedule.png" alt="Windows app, Schedule tab"></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/windows-history.png" alt="Windows app, History tab"></td>
<td width="50%"><img src="docs/screenshots/windows-map.png" alt="Windows app, Map tab"></td>
</tr>
</table>

### Linux (KDE Plasma)

<table>
<tr>
<td width="50%"><img src="docs/screenshots/climate.png" alt="Plasma widget, Climate tab"></td>
<td width="50%"><img src="docs/screenshots/schedule.png" alt="Plasma widget, Schedule tab"></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/history.png" alt="Plasma widget, History tab"></td>
<td width="50%"><img src="docs/screenshots/map.png" alt="Plasma widget, Map tab"></td>
</tr>
</table>

*The screenshots use the built-in demo car; see [Development](#development).*

## Install

### Mac

Needs macOS 14 (Sonoma) or later on an Apple silicon Mac (M1 or newer).

1. Download `TeslaStatus-macOS.zip` from the [latest release](https://github.com/c85/tesla-status/releases/latest), unzip it and move **Tesla Status** to your Applications folder.
2. Open it. The app isn't notarized by Apple (that needs a paid developer account), so macOS blocks the first launch:
   - **macOS 15 or later:** open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to "Tesla Status".
   - **macOS 14:** right-click the app, choose **Open**, then **Open** again.
   - **Or, in Terminal** (any version): `xattr -dr com.apple.quarantine "/Applications/Tesla Status.app"`, then open it as usual.
3. Click the battery in the menu bar, then the gear → **Settings…**, and [set up your data source](#set-up). To look around first, pick **Demo car**: a made-up car whose controls work.
4. To start it automatically, turn on **Open at login** at the bottom of Settings.

After an update, macOS may ask whether Tesla Status can use its keychain item: choose **Always Allow**.

### Windows

Needs Windows 10 or 11 (64-bit).

1. Download `TeslaStatus-Windows-setup.exe` from the [latest release](https://github.com/c85/tesla-status/releases/latest) and run it. The installer isn't code-signed, so SmartScreen may warn about it: click **More info → Run anyway**.
2. Left-click the battery in the system tray, then **Settings**, and [set up your data source](#set-up). To look around first, pick **Demo car**: a made-up car whose controls work.

Windows notifications can't carry buttons here, so the hot-cabin "cool it down" action is in the panel instead.

### Linux (KDE Plasma)

Requirements:
- KDE Plasma 6
- `secret-tool` (libsecret) for keeping your token in the keyring
- `curl`, `notify-send`

Install a downloaded release:

```sh
kpackagetool6 -t Plasma/Applet -i tesla-status-*.plasmoid
```

Or install from source:

```sh
git clone https://github.com/c85/tesla-status
kpackagetool6 -t Plasma/Applet -i tesla-status/package
```

To update later, run the same command with `-u` instead of `-i`.

Then right-click your panel or desktop, choose **Add Widgets…** and add **Tesla Status**.

## Set up

Open the settings and choose your data source:
- **Mac:** click the battery in the menu bar, then the gear → **Settings…**. Tokens are saved with **Save to Keychain** and take effect right away.
- **Windows:** left-click the tray icon, then **Settings**. Tokens are saved with **Save token**; click **Save** to finish.
- **Linux:** right-click the widget → **Configure…**. Tokens are saved with **Save to keyring**; click **Apply** to finish.

### Home Assistant
1. In Home Assistant, open your profile → **Security** → **Long-lived access tokens** → **Create token**.
2. In the settings:
   1. Enter your Home Assistant URL, e.g. `https://homeassistant.example.ts.net`. The Mac app needs `https`. The Windows app and the Linux widget also accept plain `http`, e.g. `http://homeassistant.local:8123`, but then the token is sent in the clear.
   2. Paste the token and save it.
3. The car is found automatically. If you have several, enter the entity prefix of the one you want. For `sensor.my_car_battery_level`, the prefix is `my_car`.

The garage button and the "at home" charging cost use Home Assistant's home zone.

### Tessie
1. Create an API token in the Tessie dashboard: **Settings → API**.
2. Choose **Tessie**, paste the token and save it.
3. The first car on the account is used unless you enter a VIN.
4. Park at home and set home to the car's current location: on the Mac, the gear → **Set Home to the Car's Current Location**; on Windows, **Settings → Use the car's location** under Home location; on Linux, right-click the widget → **Set home to the car's current location**. This enables the garage button and home charging cost.

### Teslemetry
1. Create an access token in the Teslemetry console.
2. Install Teslemetry's virtual key on the car, which is needed for commands: open <https://tesla.com/_ak/teslemetry.com> on your phone.
3. Choose **Teslemetry**, paste the token and save it. Set your home location as for Tessie.

Teslemetry's cached vehicle data is read, which never wakes the car. It's read every 5 minutes, or every minute while you're driving or charging or have the panel open. Commands, and refreshes while the car is awake, may use Teslemetry credits.

## Schedules

The Schedule tab works differently depending on the data source.

**Tessie and Teslemetry** use the car's own schedules, the same ones the Tesla app shows. A change in either place shows up in both. A schedule applies at a location; new ones use the car's current location, as the app does. If the car is asleep, wake it from the tab to load its schedules.

**Home Assistant** can't reach the car's own schedules through its Tesla integrations. Instead, your schedules run as Home Assistant automations:
- **Charging:** HA turns charging on at the start time and off at the stop time. The car still stops at its charge limit.
- **Departure:** HA turns on climate a set number of minutes before the departure time, at an optional temperature. It turns climate off again 30 minutes after, unless the car is being driven.

Things to know about the Home Assistant version:
- The automations appear in HA as "Tesla Status · …". Their IDs start with `tesla_status_`, and Tesla Status never touches any other automation.
- They run even when your computer is off.
- The Mac app, the Windows app and the Plasma widget list and edit the same automations.
- They don't appear in the Tesla app. Leave scheduled charging off in the app so the two don't fight.
- The token's HA user must be an administrator to create automations.

## Car picture (optional)

Choose your paint and model in the settings to see Tesla's own render of your car. Add trim, wheel and interior option codes to match your configuration exactly. Without a paint, a simple drawn car is shown instead.

Tesla only draws the newer paints (such as Stealth Grey or Ultra Red) with a full set of codes. For a Model Y, the Mac app fills in the example codes below for any you leave blank.

You can find your codes in:
- the Tesla app or your order details
- Tessie's or Teslemetry's vehicle data (`vehicle_config`)
- third-party option-code lists

| | Example codes |
|---|---|
| Model Y (2025) | trim `MTY48`, wheels `WY19P`, interior `IPB7` |
| Paint | Stealth Grey `PN01`, Pearl White `PPSW`, Diamond Black `PX02`, Quicksilver `PN00`, Ultra Red `PR01` |

## Privacy

- Vehicle data goes only between your computer and the source you chose.
- Your token is kept in your system's secure storage, never in a settings file:
  - **Mac:** your login keychain.
  - **Windows:** Windows Credential Manager. The panel's own code never sees it; the app's Rust side adds it to each request.
  - **Linux:** your desktop keyring (KWallet or GNOME Keyring) through the Secret Service API.
- Outside services:
  - **Map and street name:** Apple Maps and Apple's geocoder on the Mac; OpenStreetMap tiles and Nominatim lookups on Windows and Linux (on Linux, tiles are cached for 30 days). These send the car's approximate position. You can turn the map off in the settings.
  - **Car picture:** Tesla's configurator images, only if you choose a paint. No vehicle data is sent.
- Battery history for Tessie and Teslemetry is kept locally: in `~/Library/Application Support/TeslaStatus/` on the Mac, `%APPDATA%\dev.teslastatus.windows\` on Windows and `~/.cache/plasma-tesla-ha/` on Linux.

## Development

### Mac

- **Build:** run `macos/build.sh` on a Mac with the Xcode command line tools. It makes `macos/build/Tesla Status.app` and `TeslaStatus-macOS.zip`. Add `--install` to also copy it to Applications and start it.
- **Signing your own builds:** each build looks like a new app to macOS, so it asks again for keychain access. To stop that, run `macos/build.sh --make-cert --install` once. It makes a free, self-signed signing certificate in your login keychain (macOS asks for your password to trust it) and signs every later build with it. After one last **Always Allow**, rebuilds keep their access. The certificate is valid only on your Mac; delete "Tesla Status Local Signing" in Keychain Access to remove it.
- **Tests:** `cd macos && swift test` runs the unit tests (vehicle detection, history and charging sessions, schedules, the cloud-to-Home Assistant translation, retry back-off). CI runs them before every build.
- **Demo car and screenshots:** `TeslaStatus --preview <tab> --out file.png [--dark]` opens the panel with the demo car, "Starlight", saves a picture and quits. `<tab>` is `overview`, `climate`, `schedule`, `history` or `map`; add `--asleep` to show the car asleep, with the Wake button. It doesn't change your own settings. The Mac screenshots above were made this way, and CI makes the same pictures on every push.

### Windows

A [Tauri 2](https://tauri.app) app in `windows/`: the panel is plain HTML/CSS/JS in `windows/ui/` (no bundler), and the Rust side in `windows/src-tauri/` handles requests (adding the token), Credential Manager, settings, local battery history, geocoding and the tray icon. The panel window stays loaded while hidden, so polling, notifications and the tray icon keep working with it closed.

Prerequisites: Node 20+, [Rust](https://rustup.rs) (MSVC toolchain), Visual Studio Build Tools with "Desktop development with C++", and WebView2 (preinstalled on Windows 11).

```powershell
cd windows
npm install
npm run dev          # run with the tray icon
npm run build        # NSIS installer in src-tauri/target/release/bundle/nsis
cd src-tauri; cargo test
npm run icons        # the tray icons, and the app icons from src-tauri/icons/source.png (the Mac icon)
```

- **Demo car:** choose **Demo car** in Settings to use a made-up car, "Starlight", with no account. Its controls work: lock, climate, heaters, charging, trunks, schedules and the rest change the demo car until the app restarts. Only the map tiles and the car picture are downloaded.
- **Screenshots:** `node scripts/screenshots.mjs [outDir] [--dark]` saves a picture of each tab of the panel with the demo car (`--asleep`: the Overview with the car asleep and the Wake button), rendered in Edge (or Chrome) with a stand-in for the Rust side. Without `outDir` it writes to `docs/screenshots/`. CI makes the same pictures on every push.

### Linux

- **Demo car:** set `backend=demo` in the widget's config to use a made-up car, "Starlight", with no account. Its controls work, as on the Mac and Windows: they change the demo car until Plasma restarts. It makes no network requests for vehicle data; the map tiles and the car picture still download. There's no option for it in the settings page; it's for development and screenshots.
- **Screenshots:** `tools/screenshots.sh` regenerates the widget's screenshots from the demo car. It needs `plasmoidviewer`, which is in the `plasma-sdk` package. Without Plasma (on a Mac, say), run it in Docker: `docker build -t tesla-plasma tools/plasma-docker`, then `docker run --rm -v "$PWD":/repo tesla-plasma /repo/tools/plasma-docker/run.sh` from the repo root.
- **Testing changes:** run `plasmoidviewer -a package` to try the widget in its own window without touching your panel.
- **Lint:** CI runs `qmllint` on the QML and fails on syntax errors, and `shellcheck` on the shell scripts. To run qmllint yourself without a Qt install, `pip install PySide6-Essentials` gives you `pyside6-qmllint`.

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).

This project is not affiliated with Tesla, Inc., Tessie or Teslemetry.

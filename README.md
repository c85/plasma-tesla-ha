# Tesla Status: a KDE Plasma widget and Mac menu bar app

A Plasma 6 widget, and a [Mac menu bar app](#macos-app), that shows your Tesla's battery, charging, climate, location and doors in the panel or on the desktop, with controls for lock, climate, charging, trunks and more.

<p align="center"><img src="docs/screenshots/overview.png" alt="Overview tab: battery ring, charging details, car picture and controls" width="420"></p>

It can get its data from any of these sources:

| Source | What you need | Controls | Battery history | Schedules |
|---|---|---|---|---|
| **Home Assistant** | Home Assistant with the **Tesla Fleet**, **Teslemetry** or **Tessie** integration, plus a long-lived access token | ✅ | From Home Assistant | Run as HA automations |
| **Tessie** *(experimental)* | A Tessie subscription and API token | ✅ | Recorded by the widget | The car's own schedules |
| **Teslemetry** *(experimental)* | A Teslemetry subscription and API token | ✅ (needs Teslemetry's virtual key on the car) | Recorded by the widget | The car's own schedules |

> The Tessie and Teslemetry sources were written from their API documentation and haven't been tested against a real account yet. Bug reports are welcome.

## Features

- **Panel icon:** a battery ring with the charge percentage or range. It turns into a warning when something needs attention.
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
- **Map tab:** an OpenStreetMap view of where the car is, with the street name.
- **Controls:** lock/unlock, frunk, trunk, charge port, sentry, flash lights, wake and HomeLink (shown when the car is near home). Unlock, wake and the garage need a second click to confirm.
- **Notifications:**
  - charging finished or stopped early
  - car left unlocked or open while away
  - hot cabin, with a "cool it down" button
- **When the car is asleep:** the widget shows the last known values and marks them as stale instead of showing blanks.

<table>
<tr>
<td><img src="docs/screenshots/climate.png" alt="Climate tab"></td>
<td><img src="docs/screenshots/schedule.png" alt="Schedule tab"></td>
</tr>
<tr>
<td><img src="docs/screenshots/history.png" alt="History tab"></td>
<td><img src="docs/screenshots/map.png" alt="Map tab"></td>
</tr>
</table>

*The screenshots use the built-in demo car; see [Development](#development).*

## Install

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
git clone https://github.com/c85/plasma-tesla-ha
kpackagetool6 -t Plasma/Applet -i plasma-tesla-ha/package
```

To update later, run the same command with `-u` instead of `-i`.

Then right-click your panel or desktop, choose **Add Widgets…** and add **Tesla Status**.

## macOS app

A native menu bar app with the same tabs, data sources and schedules as the widget. It shows the battery in the menu bar; click it for the full panel. Needs macOS 14 (Sonoma) or later on an Apple silicon Mac (M1 or newer).

<p align="center"><img src="docs/screenshots/macos-overview.png" alt="The Mac app's panel, Overview tab" width="420"></p>

1. Download `TeslaStatus-macOS.zip` from the [latest release](https://github.com/c85/plasma-tesla-ha/releases/latest), unzip it and move **Tesla Status** to your Applications folder.
2. Open it. The app isn't notarized by Apple (that needs a paid developer account), so macOS blocks the first launch:
   - **macOS 15 or later:** open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to "Tesla Status".
   - **macOS 14:** right-click the app, choose **Open**, then **Open** again.
3. Click the car in the menu bar, then the gear → **Settings…**. Choose your data source and paste your token (see [Set up](#set-up)). The token is kept in your login keychain. To look around first, pick **Demo car**.

After an update, macOS may ask whether Tesla Status can use its keychain item: choose **Always Allow**.

Schedules made as Home Assistant automations are shared: the widget and the Mac app list and edit the same ones.

To build it yourself, run `macos/build.sh` on a Mac with the Xcode command line tools. Add `--install` to also copy it to Applications and start it.

Each build you make yourself looks like a new app to macOS, so it asks again for keychain access. To stop that, run `macos/build.sh --make-cert --install` once. It makes a free, self-signed signing certificate in your login keychain (macOS asks for your password to trust it) and signs every later build with it. After one last **Always Allow**, rebuilds keep their access. The certificate is valid only on your Mac; delete "Tesla Status Local Signing" in Keychain Access to remove it.

## Set up

Open the widget's settings (right-click → **Configure…**) and choose your data source.

### Home Assistant
1. In Home Assistant, open your profile → **Security** → **Long-lived access tokens** → **Create token**.
2. In the widget settings:
   1. Enter your Home Assistant URL, e.g. `http://homeassistant.local:8123`.
   2. Paste the token and click **Save to keyring**.
   3. Click **Apply**.
3. The car is found automatically. If you have several, enter the entity prefix of the one you want. For `sensor.my_car_battery_level`, the prefix is `my_car`.

The garage button and the "at home" charging cost use Home Assistant's home zone.

### Tessie
1. Create an API token in the Tessie dashboard: **Settings → API**.
2. Choose **Tessie**, paste the token, click **Save to keyring**, then **Apply**.
3. The first car on the account is used unless you enter a VIN.
4. Park at home, right-click the widget and choose **Set home to the car's current location**. This enables the garage button and home charging cost.

### Teslemetry
1. Create an access token in the Teslemetry console.
2. Install Teslemetry's virtual key on the car, which is needed for commands: open <https://tesla.com/_ak/teslemetry.com> on your phone.
3. Choose **Teslemetry**, paste the token, click **Save to keyring**, then **Apply**. Set your home location as for Tessie.

The widget reads Teslemetry's cached vehicle data, which never wakes the car. It reads every 5 minutes, or every minute while you're driving or charging or have the popup open. Commands, and refreshes while the car is awake, may use Teslemetry credits.

## Schedules

The Schedule tab works differently depending on the data source.

**Tessie and Teslemetry** use the car's own schedules, the same ones the Tesla app shows. A change in either place shows up in both. A schedule applies at a location; new ones use the car's current location, as the app does. If the car is asleep, wake it from the tab to load its schedules.

**Home Assistant** can't reach the car's own schedules through its Tesla integrations. Instead, the widget runs your schedules as Home Assistant automations:
- **Charging:** HA turns charging on at the start time and off at the stop time. The car still stops at its charge limit.
- **Departure:** HA turns on climate a set number of minutes before the departure time, at an optional temperature. It turns climate off again 30 minutes after, unless the car is being driven.

Things to know about the Home Assistant version:
- The automations appear in HA as "Tesla Status · …". Their IDs start with `tesla_status_`, and the widget never touches any other automation.
- They run even when your computer is off.
- They don't appear in the Tesla app. Leave scheduled charging off in the app so the two don't fight.
- The token's HA user must be an administrator to create automations.

## Car picture (optional)

With paint, trim, wheel and interior option codes set, the widget shows Tesla's own render of your configuration. Without them, it draws a simple top-down car in your paint colour.

You can find your codes in:
- the Tesla app or your order details
- Tessie's or Teslemetry's vehicle data (`vehicle_config`)
- third-party option-code lists

| | Example codes |
|---|---|
| Model Y (2025) | trim `MTY48`, wheels `WY19P`, interior `IPB7` |
| Paint | Stealth Grey `PN01`, Pearl White `PPSW`, Diamond Black `PX02`, Quicksilver `PN00`, Ultra Red `PR01` |

## Privacy

- Your token is stored in your desktop keyring (KWallet or GNOME Keyring) through the Secret Service API. It is never written to the widget's settings file.
- Vehicle data goes only between your computer and the source you chose.
- The widget also uses these outside services:
  - OpenStreetMap map tiles and Nominatim street-name lookups. These send the car's approximate position. Tiles are cached locally for 30 days. You can turn the map off in the settings.
  - Tesla's configurator images, only if you enable the car picture. No vehicle data is sent.
- Battery history for Tessie and Teslemetry is kept locally in `~/.cache/plasma-tesla-ha/`.
- The Mac app keeps its token in your login keychain, uses Apple Maps and Apple's geocoder instead of OpenStreetMap, and keeps battery history in `~/Library/Application Support/TeslaStatus/`.

## Development

- **Demo car:** set `backend=demo` in the widget's config to use a made-up car, "Starlight", with no account. It makes no network requests for vehicle data; the map tiles and the car picture still download. There's no option for it in the settings page; it's for development and screenshots.
- **Screenshots:** `tools/screenshots.sh` regenerates the README screenshots from the demo car. It needs `plasmoidviewer`, which is in the `plasma-sdk` package.
- **Testing changes:** run `plasmoidviewer -a package` to try the widget in its own window without touching your panel.

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).

This project is not affiliated with Tesla, Inc., Tessie or Teslemetry.

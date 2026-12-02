# AirBattery Plus: customization notes

Modified copy of [lihaoyun6/AirBattery](https://github.com/lihaoyun6/AirBattery) (commit `134e02f`, version 1.6.3), adapted for macOS 27 / Xcode 27 with changes of its own.

Name: **AirBattery Plus** · identifier `net.etchevarne.AirBatteryPlus` · no Sparkle (it does not update itself).

## 0. Git

The changes live in the **`plus`** branch. `main` is left identical to the original project.

- **Every new change is committed to this branch**, in English, with a message explaining what and why. Update this file if anything documented here changes.
- **Commits use GitHub's anonymous email.** `origin` is the original author's repository: never push to it. `fork` is this version's repository.
- **To bring in upstream changes:** `git fetch origin`, then `git merge origin/main` while on `plus`. Resolve conflicts by keeping the changes described in this document.
- `build/` and `build.log` are generated and are not committed.

---

## 1. Build and install

### Requirements
- Xcode. If it is not the active one, point `DEVELOPER_DIR` to it (example below).
- Xcode license accepted (once):
  ```bash
  sudo xcodebuild -license accept
  ```

### Build
From the repository folder. Ad-hoc signing, the macOS 12 minimum and the identifier are already set in the project. Increase `CURRENT_PROJECT_VERSION` (latest: **179**) whenever the widgets change.

```bash
# Only if Xcode is not in the default location:
# export DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer
xcodebuild -project AirBattery.xcodeproj -scheme AirBattery -configuration Release -derivedDataPath build build
```

### Install
```bash
osascript -e 'quit app id "net.etchevarne.AirBatteryPlus"'; sleep 2
rm -rf "/Applications/AirBattery Plus.app"
ditto "build/Build/Products/Release/AirBattery Plus.app" "/Applications/AirBattery Plus.app"
open "/Applications/AirBattery Plus.app"
```

---

## 2. Changes

### macOS 27 compatibility
- Added `import ServiceManagement` in `AirBattery/Supports/AirBatteryApp.swift`.
- **Settings did not open:** `openSettingPanel()` (`ViewModel/ContentView.swift`) finds the menu item by its `⌘,` shortcut instead of a fixed position.

### Reading devices
- **Non-Apple Bluetooth accessories** (NuPhy, Logitech MX, Beoplay): read through the system power source API (`IOPSCopyPowerSourcesByType`) in `BTDBattery.getPowerSourceDevices()`. macOS 27 redacts this data in the Bluetooth logs, so the original method no longer worked.
- **Bug fixed in `logReader.sh`:** `IFS=$'\n'` made `log show` always fail.
- **iPhone / Apple Watch:** the iPhone is queried every minute (previously only at launch). Every libimobiledevice call has a timeout and two scans never run at once.
- **iPads:** "Include iPads" option in Settings (`readIPad`, on by default). Apple Pencil depends on it.
- **"Plugged in"** (`acPowered`): `ExternalConnected` for iPhone; the "AC Power" state for accessories.
- **Charging status of Logitech devices** (option of the same name, `readLogitech`, off by default): macOS only receives their level, so `LogitechHIDPP` (at the end of `BTDBattery.swift`) asks them directly over Logitech's HID++ 2.0 protocol (`UNIFIED_BATTERY` feature, `0x1004`, on channel `0xFF43`), the same one Logi Options+ uses. It coexists with Options+.
- **Devices on a Logi Bolt receiver** (same option): macOS only sees the receiver, so these are not power sources. `LogitechHIDPP.receiverDevices()` opens the receiver's vendor interface (`0xFF00`, product `0xC548`), asks the six pairing slots for name, level and charging state, and keeps the Bluetooth names so widget selections survive switching connections (`MX Creative Dialpad` → `MX Dialpad`). A sleeping or switched-off device does not answer and ages out like any offline device. Unifying receivers are not covered. Tested with an MX Master 3S and an MX Creative Dialpad; charging state through the receiver is untested.

### Stability
- **Process leak:** when a timeout expires, the whole process group is terminated (`killpg` in `process()`, `Supports.swift`). Previously dozens of `idevicesyslog` processes were left behind.
- **Crashes from memory corruption:** several threads used the device list, the cached `system_profiler` output and the list of accessory names at the same time. Each is now protected by a lock. Classes used from background threads read settings with `StoredSetting` instead of `@AppStorage`, and scans call IOBluetooth only on the main thread (`onMainThread`, never while holding a lock).
- **Beoplay audio dropouts:** the app requested 20 to 100 BLE connections per minute and never closed them. `BLEBattery.swift` now makes one attempt per device at a time, at most once a minute; it disconnects after 5 seconds and gives up after 10 if there is no answer. Turning off `readBLEDevice` avoids these connections entirely.

### Visual style
Everything is centralized in `AirBattery/Supports/Supports.swift`:

| Element | Where | Value |
|---|---|---|
| Color of the uncharged part | `ringTrackColor` | `#F30000` |
| Rings | `struct BatteryRing` | Separate charged and uncharged arcs, round caps |
| Gap between arcs | `lineWidth * 1.8` | Higher = wider gap |
| Red first (starts at the top, clockwise) | `unchargedFirst: true` | Only in the 4-ring widget (`MediumWidgetView`) |
| Dimmed widget (macOS monochrome mode) | `AccentAwareBatteryRing` / `content(accented:)` | Uncharged arc in 40% white; white badge with the bolt cut out |
| Critical battery (≤ 10%) | `getRingColor` | Charged arc in yellow, to tell it apart from the red |
| Uncharged remnant | `remnant` in `BatteryRing` | If the red arc is too short to draw, a red dot as wide as the ring remains; it is hidden when the charging badge appears (which then takes the green color) |
| Charging badge | `charging:` in `BatteryRing` | Circle of `lineWidth * 2.6`, `bolt.fill` at 65%, color of the arc underneath |
| When the bolt appears | calls to `BatteryRing` | When charging **or** plugged in |
| Empty widget slots | `.opacity(item.deviceType == "blank" ? 0 : 1)` | Invisible |

### Icons
In `getDeviceIcon()` / `getDeviceIconScale()` (`Supports.swift`):

| Device (name contains) | Icon | Scale |
|---|---|---|
| `dialpad` | `dial.low.fill` | 1.3× |
| `Beoplay H9` | `headphones.over.ear` | 1× |

The icons are in `Assets.xcassets/Device Icon/` as @1x/@2x/@3x PNGs generated from the SF Symbols, marked as *template*.

### "Batteries (Selected)" widget
- Medium size, 4 selectable devices, with percentage.
- Code: `SelectDevicesIntent` and `DeviceOptionsProvider` in `widget/AppIntent.swift`; `batteryWidgetSelected` in `widget/BatteryWidget.swift`.
- Uses plain text options (`DynamicOptionsProvider`). A custom `AppEntity` does not work because macOS cannot resolve it for this widget.
- Remembers every device ever seen in `knownDevices.json`, inside the widget container.

---

## 3. Usage

### Configuring "Batteries (Selected)"
1. Right-click the desktop → **Edit Widgets…** → **AirBattery Plus** → **"Batteries (Selected)"**.
2. Right-click the widget → **Edit "Batteries (Selected)"** → choose **Device 1** to **Device 4**.
3. Slots that are unassigned, or whose device is disconnected, stay empty.

### Apple Watch
It is read through the iPhone it is paired with:
1. Connect the iPhone with a cable and tap **Trust**.
2. In Finder → iPhone → **General**, enable **"Show this iPhone when on Wi-Fi"**.
3. From then on it works without the cable, with the iPhone and the Mac on the same Wi-Fi network.

On the Mac used for testing, Wi-Fi only worked after Xcode installed its device components, which happened when running `xcrun devicectl list devices`. If the Watch stops showing up, try running it:
```bash
xcrun devicectl list devices
```

Limitation: reading the Watch through the iPhone only reports whether it is "charging", not whether it is plugged in; at 100% on its charger the bolt is not shown.

### Beoplay H9i: no bolt while charging
This is a limitation of the headphones, not a bug: they report their battery over the HFP profile, which only carries the level (in 10% steps) and never the charging state (`Is Charging: 0`, `Battery Power` even when plugged in). Apple's own widget does not show it either. Inferring it from a rising level was considered and rejected.

### Input Monitoring permission (Logitech)
To read whether a Logitech device is charging, the app needs **System Settings → Privacy & Security → Input Monitoring → AirBattery Plus enabled**. macOS requires it to open any channel of a mouse or keyboard. The code only uses Logitech's battery channel (`0xFF43`) and does not record keys or movement.

- **Check the permission after every rebuild:** with ad-hoc signing, macOS identifies the app by the fingerprint of its binary, so the permission may stop being valid. If a plugged-in mouse does not show the bolt, turn AirBattery Plus off and on again in that list (or remove it with **−** and add it with **+**), and reopen the app.
- Without the permission everything else keeps working, but Logitech devices only show their level, with no charging bolt.

### Recommended settings
- **Remove Offline Device:** "after 60min" or "Never", if the Watch comes and goes.

---

## 4. Troubleshooting

| Symptom | Cause / solution |
|---|---|
| A new widget does not appear in the gallery | Increase `CURRENT_PROJECT_VERSION`, reinstall, and close and reopen the widget panel. |
| The widget ignores its configuration | Remove it and add it again (it keeps the configuration in the old format). |
| A device is missing from the widget menu | It appeared recently: wait a minute with the app open. |
| The Watch does not appear | Check whether the Mac sees the iPhone: `…/libimobiledevice/bin/idevice_id -n` (inside the app). If it is listed but returns `Mux error -8`, run `devicectl list devices`. |
| The iPhone appears but the Watch does not (e.g. after coming back home) | The iPhone is being read over Bluetooth, which does not include the Watch, because `usbmuxd` got stuck and cannot see the iPhone over Wi-Fi (`idevice_id -n` does not list it). Restart it: `sudo killall usbmuxd` (macOS reopens it by itself). `launchctl kickstart` is blocked by SIP, and restarting the iPhone's Wi-Fi is not enough. |
| A plugged-in Logitech mouse does not show the bolt | "Charging status of Logitech devices" is off, or the Input Monitoring permission is missing (see "Usage"). After rebuilding, enable it again and reopen the app. |
| Bluetooth audio dropouts | Check that `readBLEDevice` is off: `defaults read net.etchevarne.AirBatteryPlus readBLEDevice` → `0`. |
| Leftover processes | `ps -axo command \| grep -c '[A]irBattery Plus.app/Contents/Resources/libimobiledevice'` should print 0 or a small number. |

---

## 5. Security review (summary)

The original project was reviewed before building; no prompt injection or malicious code was found. Points to keep in mind:
- Precompiled libimobiledevice binaries in `AirBattery/libimobiledevice/`. They match the original project but are not built from source here.
- Installing the `airbattery-plus` CLI asks for an administrator password (it creates a symlink in `/usr/local/bin`).
- **Nearcast:** the file name in a remote message is not sanitized (`Multipeer.swift`). It is only exploitable by someone nearby who knows your Group ID. Leave it off if you do not use it.

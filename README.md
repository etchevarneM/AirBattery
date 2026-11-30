# 
<p align="center">
<img src="./AirBattery/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="200" height="200" />
<h1 align="center">AirBattery Plus</h1>
<h3 align="center">Get battery usage of all devices on Mac and show them on the Dock / StatusBar / Widgets!<br><a href="https://github.com/lihaoyun6/AirBattery">[Original project]</a></h3> 
</p>

> [!IMPORTANT]
> **This is an unofficial, modified version of [AirBattery](https://github.com/lihaoyun6/AirBattery) by [@lihaoyun6](https://github.com/lihaoyun6)**, based on v1.6.3 (commit `134e02f`) and modified between September and November 2026. It is not affiliated with or supported by the original author: please report issues with this version here, not upstream. Licensed under [AGPL-3.0](./LICENSE), like the original.

## What is different
**Added**
- Third-party Bluetooth accessories are read from the macOS power source list, since macOS 27 redacts the Bluetooth logs the original relies on.
- "Batteries (Selected)" widget: choose which 4 devices it shows (macOS 14+).
- Optional charging status for Logitech Bluetooth devices over HID++.
- The charging badge is also shown for devices that are plugged in but full.
- Rings redesigned (separate charged / uncharged arcs), also adapted to dimmed and tinted widgets. Empty widget slots are hidden.
- Option to exclude iPads, and icons for the MX Dialpad and Beoplay H9.

**Fixed**
- Builds with Xcode 27; the Settings window opens on macOS 27.
- Leaked `idevicesyslog` processes, constant BLE reconnections (which caused Bluetooth audio glitches) and lost device updates.
- Crashes caused by several threads changing the same data at once.
- iPhone and Apple Watch are rescanned periodically, with timeouts.

**Removed or changed**
- Requires macOS 12 or later (the original supports macOS 11).
- No automatic updates (Sparkle was removed).
- Own identifier (`net.etchevarne.AirBatteryPlus`), URL scheme (`airbatteryplus://`) and command (`airbattery-plus`), so it does not clash with the original. Do not run both at the same time.

**Good to know**
- Reading accessories uses `IOPSCopyPowerSourcesByType`, which is not a public macOS API and could change.
- "Charging status of Logitech devices" is off by default because macOS requires the **Input Monitoring** permission for it. Only the Logitech battery channel is used. With ad-hoc signing you may have to grant it again after each build.
- Tested on a single Mac (Apple Silicon, macOS 27). Reports from other setups are welcome.

## Screenshots
*This version's widgets, rendered from the app's own views with sample data.*
<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./img/widgets_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="./img/widgets_light.png">
  <img alt="AirBattery Plus widgets" src="./img/widgets_light.png" width="840"/>
</picture>
</p>

## Installation and Usage
### System Requirements:
- macOS 12.0 and Later

### Build from source:
There are no prebuilt downloads yet. With Xcode installed:

```bash
git clone https://github.com/etchevarneM/AirBattery.git
cd AirBattery
xcodebuild -project AirBattery.xcodeproj -scheme AirBattery -configuration Release -derivedDataPath build build
ditto "build/Build/Products/Release/AirBattery Plus.app" "/Applications/AirBattery Plus.app"
```

The app is signed ad hoc, so no Apple developer account is needed.

### Usage: 
- After AirBattery is started, it will be displayed on both the Dock and the status bar by default, or only one of them (can be configured)  

- AirBattery will automatically search for all devices supported by the **"Nearbility Engine"** without manual configuration.  
- Click the Dock icon / status bar icon, or add a widget to view the battery usage of your devices.  
- You can also use the **"Nearcast"** feature to check the battery usage of other Macs and their peripherals in the LAN at any time.  
- You can also change the status bar icon to a real-time battery icon in preferences, just like the one that comes with the system.  
- If necessary, you can hide certain devices in the Dock menu or status bar menu, and unhide them at any time.  

## Q&A
**1. Why is my iPhone / iPad / Apple Watch not showing up?**
> Please make sure the iPhone / iPad has trusted this Mac ***(and connected the Mac with a data cable at least once while AirBattery is running to pair)***. Then just make sure it is on the same LAN as the Mac.  

**2. Does my Apple Watch need to be pre-connected?**
> No, when AirBattery detects a paired iPhone via WiFi or USB, it will automatically read the battery data of the Apple Watch paired with it **(iPhone discovered via Bluetooth does not support reading the watch battery!)** 

**3. Why do some device name have a ⚠️ symbol?**
> If this symbol appears, it means that the device has not updated its battery information for more than ten minutes, and may be offline or turned off.  

**4. My iPhone is not connected to WiFi, can I get the battery info?**
> Please install AirBattery Plus, enable the **`iPhone / iPad(Cellular) over BT`** in the preferences, and keep the device's Bluetooth turned on ***(Only supports iPhone or cellular iPad!)***  

**5. Why does AirBattery need Bluetooth permission?**
> AirBattery needs Bluetooth to capture packets from peripheral devices in order to parse their battery information.  

## Support the original author
Donations go to @lihaoyun6, author of AirBattery.

<img src="./img/donate.png" width="350"/>

## Thanks
[libimobiledevice](https://github.com/libimobiledevice/libimobiledevice) @libimobiledevice  
> AirBattery uses executable files and runtime libraries compiled from libimobiledevice based on version `73b6fd1`. Feel free to compile and replace them if in doubt.

[comptest](https://gist.github.com/nikias/ebc6e975dc908f3741af0f789c5b1088) @nikias  
> AirBattery uses executable files compiled based on this source code. Feel free to compile and replace them if in doubt.  

[MultipeerKit](https://github.com/insidegui/MultipeerKit) @insidegui  
> AirBattery uses MultipeerKit for symmetric multi-end communication within the LAN  

[ChatGPT](https://chat.openai.com) @OpenAI  
> Some of the code in this project is generated or refactored by ChatGPT.  

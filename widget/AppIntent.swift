//
//  AppIntent.swift
//  AirBattery
//
//  Created by apple on 2024/6/6.
//

import WidgetKit
import AppIntents

@available(macOS 14.0, *)
struct ConfigurationAppIntent: WidgetConfigurationIntent {
    nonisolated(unsafe) static var title: LocalizedStringResource = "Configuration"
    nonisolated(unsafe) static var description = IntentDescription("AirBattery battery usage widget")
    
    @Parameter(title: LocalizedStringResource("Enter Device Name"), default: "")
    var deviceName: String
    
    init(deviceName: String) {
        self.deviceName = deviceName
    }
    
    init() {
        self.deviceName = ""
    }
}

// Lists the devices the user can pick in the widget configuration.
// Plain String options avoid a custom AppEntity, which the system fails to
// resolve for this widget (the entity type is not registered for the host app).
@available(macOS 14.0, *)
struct DeviceOptionsProvider: DynamicOptionsProvider {
    func results() async throws -> [String] {
        var data = AirBatteryModel.readData()
        for ncFile in getFiles(withExtension: "json", in: ncFolder) {
            data += AirBatteryModel.ncGetAll(url: ncFile, fromWidget: true)
        }
        return rememberDeviceNames(data)
    }
}

// Merges the current devices into the list of every device seen so far, so
// devices that are briefly offline (e.g. right after launch) can still be picked
func rememberDeviceNames(_ devices: [Device]) -> [String] {
    let url = fd.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("knownDevices.json")
    var names = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: url))) ?? []
    var changed = false
    for d in devices where d.deviceType != "blank" && !d.deviceName.isEmpty && !names.contains(d.deviceName) {
        names.append(d.deviceName)
        changed = true
    }
    if changed, let json = try? JSONEncoder().encode(names) { try? json.write(to: url) }
    return names
}

@available(macOS 14.0, *)
struct SelectDevicesIntent: WidgetConfigurationIntent {
    nonisolated(unsafe) static var title: LocalizedStringResource = "Select Devices"
    nonisolated(unsafe) static var description = IntentDescription("Choose which devices this widget shows")
    
    @Parameter(title: "Device 1", optionsProvider: DeviceOptionsProvider()) var device1: String?
    @Parameter(title: "Device 2", optionsProvider: DeviceOptionsProvider()) var device2: String?
    @Parameter(title: "Device 3", optionsProvider: DeviceOptionsProvider()) var device3: String?
    @Parameter(title: "Device 4", optionsProvider: DeviceOptionsProvider()) var device4: String?
    
    var selectedNames: [String?] { [device1, device2, device3, device4] }
}

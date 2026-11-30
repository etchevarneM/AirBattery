//
//  BTDBattery.swift
//  AirBattery
//
//  Created by apple on 2024/6/23.
//

import SwiftUI
import Foundation
import IOBluetooth
import IOKit.ps
import IOKit.hid

class BTDBattery {
    var scanTimer: Timer?
    // Scans can overlap (the long one takes a while), so the list needs a lock
    private static let namesLock = NSLock()
    private static var allDevices = [String]()
    private static var knownNames: [String] {
        namesLock.lock()
        defer { namesLock.unlock() }
        return allDevices
    }
    private static func addName(_ name: String) {
        namesLock.lock()
        defer { namesLock.unlock() }
        if !allDevices.contains(name) { allDevices.append(name) }
    }
    @StoredSetting("readBTHID") var readBTHID = true
    
    func startScan() {
        let interval = TimeInterval(59 * updateInterval)
        scanTimer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(scanDevices), userInfo: nil, repeats: true)
        print("ℹ️ Start scanning Bluetooth HID devices...")
        scanDevices(longScan: true)
    }
    
    @objc func scanDevices(longScan: Bool = false) {
        Thread.detachNewThread {
            if self.readBTHID {
                BTDBattery.getPowerSourceDevices()
                if longScan { BTDBattery.getOtherDevice(last: "2h", timeout: 25) }
                let connects = BTDBattery.getConnected()
                let names = BTDBattery.knownNames.filter({ connects.contains($0) })
                for name in names {
                    if var device = AirBatteryModel.getByName(name) {
                        device.lastUpdate = Date().timeIntervalSince1970
                        AirBatteryModel.updateDevice(device)
                    }
                }
            }
        }
    }
    
    static func getConnected(mac: Bool = false) -> [String]{
        // IOBluetooth is not thread-safe, so talk to it on the main thread only
        return onMainThread {
            guard var bluetoothDevices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
            bluetoothDevices = bluetoothDevices.filter({ $0.isConnected() })
            if mac {
                let devices = bluetoothDevices.map({ ($0.addressString ?? "").uppercased().replacingOccurrences(of: "-", with: ":") })
                return devices.filter({ $0 != "" })
            }
            return bluetoothDevices.map({ $0.name ?? "" }).filter({ $0 != "" })
        }
    }
    
    // macOS publishes third-party Bluetooth accessory batteries as power sources.
    // This is more reliable than log scraping, which newer macOS versions redact.
    static func getPowerSourceDevices() {
        typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let sym = dlsym(handle, "IOPSCopyPowerSourcesByType") else { return }
        let copyByType = unsafeBitCast(sym, to: CopyByType.self)
        guard let info = copyByType(0)?.takeRetainedValue() else { return }
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as NSArray
        let parent = ud.string(forKey: "deviceName") ?? "Mac"
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == "Accessory Source",
                  let name = d[kIOPSNameKey] as? String,
                  let level = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            // Apple accessories (AirPods, Magic devices) are handled by other readers
            if d["Vendor ID"] as? Int == 76 { continue }
            let id = (d["Accessory Identifier"] as? String) ?? name
            let type = (d["Accessory Category"] as? String) ?? "general_bt"
            var charging = (d[kIOPSIsChargingKey] as? Bool) == true ? 1 : 0
            var external = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            // Logitech devices only report their level to macOS; ask them directly for charging state.
            // Opt-in: opening a HID device triggers the Input Monitoring permission prompt
            if ud.bool(forKey: "readLogitech"), d["Vendor ID"] as? Int == 0x046D, let status = LogitechHIDPP.shared.batteryStatus(name: name) {
                charging = status.charging ? 1 : 0
                external = status.external
            }
            addName(name)
            AirBatteryModel.updateDevice(Device(deviceID: id, deviceType: type, deviceName: name, batteryLevel: min(100, max(0, level)), isCharging: charging, acPowered: external, parentName: parent, lastUpdate: Date().timeIntervalSince1970))
        }
    }
    
    static func getOtherDevice(last: String = "10m", timeout: Int = 0) {
        let parent = ud.string(forKey: "deviceName") ?? "Mac"
        guard let result = process(path: "/bin/bash", arguments: ["\(Bundle.main.resourcePath!)/logReader.sh", "mac", last], timeout: timeout) else { return }
        let connected = getConnected(mac: true)
        var list = [[String : Any]]()
        let devices = result.components(separatedBy: "\n")
        for device in devices {
            if let json = try? JSONSerialization.jsonObject(with: Data(device.utf8), options: []) as? [String: Any] {
                if let index = list.firstIndex(where: { dict in
                    let name = dict["name"] as! String
                    let mac = dict["mac"] as! String
                    let type = dict["type"] as! String
                    let nameNow = json["name"] as! String
                    let macNow = json["mac"] as! String
                    let typeNow = json["type"] as! String
                    return (name == nameNow && mac == macNow && type == typeNow)
                }) {
                    list[index] = json
                } else {
                    list.append(json)
                }
            }
        }
        for d in list {
            let mac = d["mac"] as! String
            var name = d["name"] as! String
            let type = d["type"] as! String
            let time = d["time"] as! String
            let level = d["level"] as! Int
            let status = (d["status"] as! String) == "+" ? 1 : 0
            if name == "" { name = "\(type) (\(mac))" }
            if connected.contains(mac) {
                addName(name)
                AirBatteryModel.updateDevice(Device(deviceID: mac, deviceType: type, deviceName: name, batteryLevel: min(100, max(0, level)), isCharging: status, parentName: parent, lastUpdate: Date().timeIntervalSince1970, realUpdate: isoFormatter.date(from: time)?.timeIntervalSince1970 ?? 0.0))
            }/* else {
                if let index = allDevices.firstIndex(of: name) { allDevices.remove(at: index) }
                AirBatteryModel.updateDevice(Device(deviceID: mac, deviceType: type, deviceName: name, batteryLevel: min(100, max(0, level)), isCharging: status, parentName: parent, lastUpdate: Date(timeIntervalSince1970: 0).timeIntervalSince1970))
            }*/
        }
        
        /*guard let result = process(path: "\(Bundle.main.resourcePath!)/hidpp/bin/hidpp-list-devices", arguments: []) else { return }
        let devices = result.components(separatedBy: "\n")
        for device in devices {
            if let json = try? JSONSerialization.jsonObject(with: Data(device.utf8), options: []) as? [String: Any] {
                if var name = json["name"] as? String, let pid = json["pid"] as? String,
                   let status = json["status"] as? Int, let level = json["level"] as? Int {
                    if name == "" { name = getDeviceName("0x\(pid.uppercased())", "Logitech Device") }
                    let type = getDeviceTypeWithPID("0x\(pid.uppercased())", "hid")
                    if !(status == 1 && level == 0) {
                        AirBatteryModel.updateDevice(Device(deviceID: pid, deviceType: type, deviceName: name, batteryLevel: min(100, max(0, level)), isCharging: status, parentName: deviceName, lastUpdate: Date().timeIntervalSince1970))
                    }
                }
            }
        }*/
    }
}

// Reads charging state from Logitech devices over HID++ 2.0 (vendor usage page 0xFF43),
// the protocol Logi Options+ uses. Standard Bluetooth battery reporting only carries the level.
class LogitechHIDPP {
    static let shared = LogitechHIDPP()
    
    struct Status {
        let level: Int
        let charging: Bool
        let external: Bool
    }
    
    private let lock = NSLock()
    private var responses: [[UInt8]] = []
    // UNIFIED_BATTERY (0x1004) feature index per device name; 0 = not supported
    private var featureIndex: [String: UInt8] = [:]
    
    func batteryStatus(name: String) -> Status? {
        lock.lock(); defer { lock.unlock() }
        // Allocated first so it is freed last, after the manager and its devices are closed
        let bufferSize = 64
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x046D] as CFDictionary)
        // Filter by name here: the product key in the matching dictionary is not applied
        // to Bluetooth devices, which made one Logitech device answer for another
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let device = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first(where: {
                  IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String == name && supportsHIDPP($0)
              }) else { return nil }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        
        guard let runLoop = CFRunLoopGetCurrent() else { return nil }
        IOHIDDeviceRegisterInputReportCallback(device, buffer, bufferSize, { context, _, _, _, _, report, length in
            let reader = Unmanaged<LogitechHIDPP>.fromOpaque(context!).takeUnretainedValue()
            reader.responses.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        defer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, bufferSize, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
        }
        
        if featureIndex[name] == nil {
            // Root feature, getFeature(0x1004)
            guard let r = request(device, feature: 0x00, function: 0, params: [0x10, 0x04]) else { return nil }
            featureIndex[name] = r[4]
        }
        guard let index = featureIndex[name], index != 0,
              let r = request(device, feature: index, function: 1) else { return nil }
        // get_status: [state of charge %, level flags, charging status, external power]
        // charging status: 0 discharging, 1 charging, 2 slow charging, 3 complete, 4 error
        return Status(level: Int(r[4]), charging: r[6] == 1 || r[6] == 2, external: r[7] != 0 || (1...3).contains(r[6]))
    }
    
    private func supportsHIDPP(_ device: IOHIDDevice) -> Bool {
        let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]] ?? []
        return pairs.contains { $0[kIOHIDDeviceUsagePageKey] == 0xFF43 }
    }
    
    // Sends a long HID++ 2.0 report and waits up to 2s for the matching reply
    private func request(_ device: IOHIDDevice, feature: UInt8, function: UInt8, params: [UInt8] = []) -> [UInt8]? {
        let softwareID: UInt8 = 0x0A
        var message = [UInt8](repeating: 0, count: 20)
        message[0] = 0x11 // long report
        message[1] = 0xFF // device index for directly connected (Bluetooth) devices
        message[2] = feature
        message[3] = (function << 4) | softwareID
        for (i, b) in params.enumerated() { message[4 + i] = b }
        responses.removeAll()
        guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(message[0]), message, message.count) == kIOReturnSuccess else { return nil }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.05, false)
            if responses.contains(where: { $0.count >= 4 && $0[2] == 0xFF && $0[3] == feature }) { return nil } // HID++ error for this request
            // Match the exact reply: long report, same device index, feature, function and software ID
            if let reply = responses.first(where: { $0.count >= 8 && $0[0] == 0x11 && $0[1] == 0xFF && $0[2] == feature && $0[3] == message[3] }) { return reply }
        }
        return nil
    }
}

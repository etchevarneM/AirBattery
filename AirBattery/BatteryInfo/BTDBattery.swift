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
                BTDBattery.getReceiverDevices()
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
    
    // Mice behind a Logi Bolt receiver are not power sources for macOS: the Mac only
    // sees the receiver, so their battery has to be asked over HID++
    static func getReceiverDevices() {
        guard ud.bool(forKey: "readLogitech") else { return }
        let parent = ud.string(forKey: "deviceName") ?? "Mac"
        for d in LogitechHIDPP.shared.receiverDevices() {
            AirBatteryModel.updateDevice(Device(deviceID: d.id, deviceType: d.type, deviceName: d.name, batteryLevel: d.status.level, isCharging: d.status.charging ? 1 : 0, acPowered: d.status.external, parentName: parent, lastUpdate: Date().timeIntervalSince1970))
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
    
    struct ReceiverDevice {
        let id: String
        let name: String
        let type: String
        let status: Status
    }
    
    private static let boltReceiverPID = 0xC548
    // Names a device has over Bluetooth, so both connections show up as the same device
    private static let bluetoothNames = ["MX Creative Dialpad": "MX Dialpad"]
    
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
        startListening(device, buffer: buffer, size: bufferSize, runLoop: runLoop)
        defer { stopListening(device, buffer: buffer, size: bufferSize, runLoop: runLoop) }
        
        if featureIndex[name] == nil {
            // Root feature, getFeature(0x1004)
            guard let r = request(device, feature: 0x00, function: 0, params: [0x10, 0x04]) else { return nil }
            featureIndex[name] = r[4]
        }
        guard let index = featureIndex[name], index != 0 else { return nil }
        return unifiedBattery(device, feature: index)
    }
    
    // Battery of every device that is currently connected to a Logi Bolt receiver
    func receiverDevices() -> [ReceiverDevice] {
        lock.lock(); defer { lock.unlock() }
        let bufferSize = 64
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        // The manager only lists devices; just the receiver's vendor interface is opened,
        // never the ones that carry keystrokes or pointer movements
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x046D, kIOHIDProductIDKey: Self.boltReceiverPID] as CFDictionary)
        let receivers = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.filter {
            IOHIDDeviceGetProperty($0, kIOHIDPrimaryUsagePageKey as CFString) as? Int == 0xFF00
        } ?? []
        guard let runLoop = CFRunLoopGetCurrent() else { return [] }
        
        var found: [ReceiverDevice] = []
        for receiver in receivers {
            guard IOHIDDeviceOpen(receiver, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { continue }
            startListening(receiver, buffer: buffer, size: bufferSize, runLoop: runLoop)
            // A receiver has six pairing slots; empty or sleeping ones answer with an error
            for slot in UInt8(1)...6 {
                if let device = receiverDevice(receiver, slot: slot) { found.append(device) }
            }
            stopListening(receiver, buffer: buffer, size: bufferSize, runLoop: runLoop)
            IOHIDDeviceClose(receiver, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        return found
    }
    
    private func receiverDevice(_ receiver: IOHIDDevice, slot: UInt8) -> ReceiverDevice? {
        func feature(_ id: UInt16) -> UInt8? {
            guard let r = request(receiver, index: slot, feature: 0x00, function: 0, params: [UInt8(id >> 8), UInt8(id & 0xFF)]), r[4] != 0 else { return nil }
            return r[4]
        }
        // Root ping, to skip the slots with nobody there
        guard request(receiver, index: slot, feature: 0x00, function: 1, params: [0, 0, 0x5A]) != nil,
              let battery = feature(0x1004),
              let status = unifiedBattery(receiver, index: slot, feature: battery), (1...100).contains(status.level),
              // DEVICE_NAME_TYPE: length, name in chunks, device type
              let nameFeature = feature(0x0005),
              let length = request(receiver, index: slot, feature: nameFeature, function: 0)?[4] else { return nil }
        var bytes: [UInt8] = []
        while bytes.count < Int(length) {
            guard let r = request(receiver, index: slot, feature: nameFeature, function: 1, params: [UInt8(bytes.count)]) else { return nil }
            bytes += r.dropFirst(4).prefix(Int(length) - bytes.count)
        }
        guard let reported = String(bytes: bytes, encoding: .utf8), !reported.isEmpty else { return nil }
        let name = Self.bluetoothNames[reported] ?? reported
        let type: String
        switch request(receiver, index: slot, feature: nameFeature, function: 2)?[4] {
        case 0: type = "Keyboard"
        case 4: type = "Trackpad"
        default: type = "Mouse"
        }
        return ReceiverDevice(id: "bolt-\(name)", name: name, type: type, status: status)
    }
    
    private func unifiedBattery(_ device: IOHIDDevice, index: UInt8 = 0xFF, feature: UInt8) -> Status? {
        guard let r = request(device, index: index, feature: feature, function: 1) else { return nil }
        // get_status: [state of charge %, level flags, charging status, external power]
        // charging status: 0 discharging, 1 charging, 2 slow charging, 3 complete, 4 error
        return Status(level: Int(r[4]), charging: r[6] == 1 || r[6] == 2, external: r[7] != 0 || (1...3).contains(r[6]))
    }
    
    private func supportsHIDPP(_ device: IOHIDDevice) -> Bool {
        let pairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Int]] ?? []
        return pairs.contains { $0[kIOHIDDeviceUsagePageKey] == 0xFF43 }
    }
    
    private func startListening(_ device: IOHIDDevice, buffer: UnsafeMutablePointer<UInt8>, size: Int, runLoop: CFRunLoop) {
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, { context, _, _, _, _, report, length in
            let reader = Unmanaged<LogitechHIDPP>.fromOpaque(context!).takeUnretainedValue()
            reader.responses.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
    }
    
    private func stopListening(_ device: IOHIDDevice, buffer: UnsafeMutablePointer<UInt8>, size: Int, runLoop: CFRunLoop) {
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
    }
    
    // Sends a long HID++ 2.0 report and waits up to 2s for the matching reply
    private func request(_ device: IOHIDDevice, index: UInt8 = 0xFF, feature: UInt8, function: UInt8, params: [UInt8] = []) -> [UInt8]? {
        let softwareID: UInt8 = 0x0A
        var message = [UInt8](repeating: 0, count: 20)
        message[0] = 0x11 // long report
        message[1] = index // 0xFF = directly connected (Bluetooth); 1-6 = receiver slot
        message[2] = feature
        message[3] = (function << 4) | softwareID
        for (i, b) in params.enumerated() { message[4 + i] = b }
        responses.removeAll()
        guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(message[0]), message, message.count) == kIOReturnSuccess else { return nil }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.05, false)
            // HID++ error for this request: 0xFF from the device, 0x8F from the receiver
            if responses.contains(where: { $0.count >= 5 && $0[1] == index && ($0[2] == 0xFF || $0[2] == 0x8F) && $0[3] == feature && $0[4] == message[3] }) { return nil }
            // Match the exact reply: long report, same device index, feature, function and software ID
            if let reply = responses.first(where: { $0.count >= 8 && $0[0] == 0x11 && $0[1] == index && $0[2] == feature && $0[3] == message[3] }) { return reply }
        }
        return nil
    }
}

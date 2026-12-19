import Foundation
import IOKit

// The temperature sensors are read through IOKit's HID event system. Apple ships these
// functions in IOKit but does not document them, so they are declared here by name.
// Monitoring apps such as Stats use the same calls; a future macOS could change them,
// in which case every reading is nil and the app shows Format.missing.

@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ allocator: CFAllocator?) -> Unmanaged<AnyObject>?

@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ client: AnyObject, _ match: CFDictionary) -> Int32

@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ client: AnyObject) -> Unmanaged<CFArray>?

@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?

@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ service: AnyObject, _ type: Int64, _ options: Int32,
                                         _ timestamp: Int64) -> Unmanaged<AnyObject>?

@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ event: AnyObject, _ field: Int32) -> Double

struct TemperatureReading {
    var chipMax: Double?
    var chipAverage: Double?
    var battery: Double?
    var ssd: Double?
}

final class TemperatureReader {
    /// HID event type and usage page for temperature sensors (from Apple's IOHIDEventTypes.h).
    private static let eventTypeTemperature: Int64 = 15
    private static let usagePageVendor = 0xff00
    private static let usageTemperature = 5

    private var client: AnyObject?
    private var chipSensors: [AnyObject] = []
    private var batterySensors: [AnyObject] = []
    private var ssdSensors: [AnyObject] = []

    init() {
        guard let created = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else {
            Log.error("temperature sensors are not available")
            return
        }
        client = created
        let matching = ["PrimaryUsagePage": Self.usagePageVendor,
                        "PrimaryUsage": Self.usageTemperature] as CFDictionary
        _ = IOHIDEventSystemClientSetMatching(created, matching)
        let services = IOHIDEventSystemClientCopyServices(created)?.takeRetainedValue() as? [AnyObject] ?? []
        for service in services {
            let name = IOHIDServiceClientCopyProperty(service, "Product" as CFString)?
                .takeRetainedValue() as? String ?? ""
            if Config.chipSensorPrefixes.contains(where: name.hasPrefix) {
                chipSensors.append(service)
            } else if Config.batterySensorPrefixes.contains(where: name.hasPrefix) {
                batterySensors.append(service)
            } else if Config.ssdSensorPrefixes.contains(where: name.hasPrefix) {
                ssdSensors.append(service)
            }
        }
    }

    func read() -> TemperatureReading {
        let chip = values(chipSensors)
        return TemperatureReading(
            chipMax: chip.max(),
            chipAverage: chip.isEmpty ? nil : chip.reduce(0, +) / Double(chip.count),
            battery: values(batterySensors).max(),
            ssd: values(ssdSensors).max())
    }

    private func values(_ sensors: [AnyObject]) -> [Double] {
        let field = Int32(Self.eventTypeTemperature << 16)
        return sensors.compactMap { service in
            guard let event = IOHIDServiceClientCopyEvent(service, Self.eventTypeTemperature, 0, 0)?
                .takeRetainedValue() else { return nil }
            let celsius = IOHIDEventGetFloatValue(event, field)
            return Config.validTemperatureRange.contains(celsius) ? celsius : nil
        }
    }
}

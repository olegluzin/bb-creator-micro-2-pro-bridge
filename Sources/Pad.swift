import Foundation
import IOKit
import IOKit.hid

typealias Object = [String: Any]
struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}
func accessState() -> String {
    let value = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    if value == kIOHIDAccessTypeGranted { return "granted" }
    if value == kIOHIDAccessTypeDenied { return "denied" }
    return "unknown"
}
func dataOf(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
}
func objectOf(_ data: Data) throws -> Object {
    guard let obj = try JSONSerialization.jsonObject(with: data) as? Object else {
        throw Failure("Ожидался объект JSON")
    }
    return obj
}

final class Pad {
    let manager: IOHIDManager
    let device: IOHIDDevice
    let name: String
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 512)
    private var opened = false
    private var frame = Data()
    private var inString = false, escaped = false
    private var depth = 0, nextID = Int.random(in: 550...950)
    private var pending: Int?, response: Object?
    private var pendingMethod = ""
    var notifications: [(String, Object)] = []
    static let runMode = CFRunLoopMode(rawValue: "BBMicroHID" as CFString)

    init() throws {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        manager = mgr
        let match: Object = ["VendorID": 0x303A]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
        let candidates = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> ?? []).filter {
            let productID = IOHIDDeviceGetProperty($0, "ProductID" as CFString) as? Int
            guard productID == 0x8297 || productID == 0x8298 else { return false }
            let pairs = IOHIDDeviceGetProperty($0, "DeviceUsagePairs" as CFString) as? [[String:Int]] ?? []
            return pairs.contains { $0["DeviceUsagePage"] == 65280 && $0["DeviceUsage"] == 1 }
        }
        guard candidates.count == 1, let device = candidates.first else {
            buffer.deallocate()
            if candidates.isEmpty { throw Failure("Подключите Creator Micro 2 и разбудите микропад.") }
            throw Failure("Оставьте подключённым один Creator Micro 2.")
        }
        self.device = device
        name = IOHIDDeviceGetProperty(device, "Product" as CFString) as? String ?? "Creator Micro 2 Pro"
        let rc = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard rc == kIOReturnSuccess else {
            throw Failure(String(format: "IOHIDDeviceOpen(shared) 0x%08x, Input Monitoring %@", UInt32(bitPattern: rc), accessState()))
        }
        opened = true
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 512, { context, rc, _, _, rid, report, length in
            guard rc == kIOReturnSuccess, rid == 6, let context else { return }
            Unmanaged<Pad>.fromOpaque(context).takeUnretainedValue().receive(
                UnsafeBufferPointer(start: report, count: length))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), Self.runMode.rawValue)
    }
    deinit {
        if opened {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), Self.runMode.rawValue)
            IOHIDDeviceClose(device, 0)
        }
        buffer.deallocate()
    }
    private func receive(_ report: UnsafeBufferPointer<UInt8>) {
        let h = report.first == 6 ? 1 : 0
        guard report.count >= h + 2, report[h] == 2 else { return }
        let size = Int(report[h+1])
        guard size <= 61, report.count >= h+2+size else { return }
        for b in report[(h+2)..<(h+2+size)] {
            if depth == 0 && b != 123 { continue }
            frame.append(b)
            if inString {
                if escaped { escaped = false }
                else if b == 92 { escaped = true }
                else if b == 34 { inString = false }
            } else if b == 34 { inString = true }
            else if b == 123 { depth += 1 }
            else if b == 125 { depth -= 1 }
            if depth == 0 {
                if let obj = try? objectOf(frame) {
                    if let id = obj["id"] as? Int, pending == id, obj["method"] as? String == pendingMethod { response = obj }
                    if let m = obj["m"] as? String, m == "v.oai.hid", let p = obj["p"] as? Object {
                        if notifications.count < 64 { notifications.append((m,p)) }
                    }
                }
                frame.removeAll(keepingCapacity: true)
            }
            if frame.count > 524288 { frame.removeAll(); depth = 0; inString = false; escaped = false }
        }
    }
    @discardableResult
    func pump(_ seconds: Double) -> CFRunLoopRunResult { CFRunLoopRunInMode(Self.runMode, seconds, true) }
    func rpc(_ method: String, _ params: Any = NSNull()) throws -> Any {
        let id = nextID
        nextID = nextID == 997 ? 550 : nextID + 1
        pending = id
        pendingMethod = method
        response = nil
        defer { pending = nil; response = nil }
        let payload = Array(try dataOf(["method":method, "id":id, "params":params]))
        for start in stride(from: 0, to: payload.count, by: 61) {
            let end = min(start+61, payload.count)
            var report = [UInt8](repeating: 0, count: 64)
            report[0] = 6; report[1] = 2; report[2] = UInt8(end-start)
            report.replaceSubrange(3..<(3+end-start), with: payload[start..<end])
            let rc = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 6, report, 64)
            guard rc == kIOReturnSuccess else { throw Failure(String(format: "%@ HID 0x%08x", method, UInt32(bitPattern: rc))) }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while response == nil && ProcessInfo.processInfo.systemUptime < deadline { pump(0.04) }
        guard let reply = response, reply["error"] == nil || reply["error"] is NSNull,
              let value = reply["result"] else { throw Failure("Нет корректного ответа на \(method)") }
        return value
    }
    func keymap() throws -> Data {
        guard let result = try rpc("fs.read", ["file":"keymap.json"]) as? Object,
              let raw = result["data"] as? String else { throw Failure("fs.read: нет карты") }
        return Data(raw.utf8)
    }
    func layer() throws -> Layer {
        guard let s = try rpc("device.status") as? Object, let p = s["profile_index"] as? Int,
              let l = s["layer_index"] as? Int else { throw Failure("device.status: нет пары profile_index/layer_index") }
        return Layer(profile:p, index:l)
    }
}
struct Layer: Codable, Equatable {
    let profile: Int
    let index: Int
}

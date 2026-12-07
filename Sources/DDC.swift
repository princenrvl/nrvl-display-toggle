// DDC/CI: the monitor's own settings (brightness, volume, input), sent over the video cable.
// Apple silicon only: Intel Macs reach the I2C bus differently.
import CoreGraphics
import Foundation
import IOKit

typealias IOAVService = CFTypeRef
@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?
@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: IOAVService, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ length: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: IOAVService, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ length: UInt32) -> IOReturn

/// MCCS control codes.
enum VCP: UInt8 {
    case brightness = 0x10
    case input = 0x60
    case volume = 0x62
    case mute = 0x8D // 1 = muted, 2 = sound on
}

/// Common input codes (MCCS 0x60). Monitors may use others; Settings accepts any number.
let knownInputs: [(code: Int, name: String)] = [
    (0x0F, "DisplayPort 1"), (0x10, "DisplayPort 2"), (0x11, "HDMI 1"), (0x12, "HDMI 2"),
    (0x13, "HDMI 3"), (0x1B, "USB-C"), (0x19, "Thunderbolt"), (0x03, "DVI"), (0x01, "VGA"),
]

func inputName(_ code: Int) -> String {
    knownInputs.first { $0.code == code }?.name ?? "Input \(code)"
}

// The DDC packet checksum XORs the destination address (0x6E), the sub-address (0x51) and every byte.
func ddcPacket(_ body: [UInt8]) -> [UInt8] {
    body + [body.reduce(0x6E ^ 0x51, ^)]
}

func ddcReadRequest(_ vcp: UInt8) -> [UInt8] { ddcPacket([0x82, 0x01, vcp]) }

func ddcWriteRequest(_ vcp: UInt8, _ value: Int) -> [UInt8] {
    ddcPacket([0x84, 0x03, vcp, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
}

/// Parses a "VCP feature reply": (current, maximum), or nil for a busy, empty or mismatched reply.
func ddcParseReply(_ r: [UInt8], vcp: UInt8) -> (current: Int, max: Int)? {
    guard r.count >= 10, r[2] == 0x02, r[3] == 0x00, r[4] == vcp else { return nil }
    return (Int(r[8]) << 8 | Int(r[9]), Int(r[6]) << 8 | Int(r[7]))
}

/// Talks DDC to one monitor at a time on a background queue: each exchange takes about 50 ms.
final class DDC {
    static let shared = DDC()
    private let queue = DispatchQueue(label: "nrvl.ddc")
    private var services: [CGDirectDisplayID: IOAVService] = [:] // queue only
    private var pending: [String: Int] = [:]                      // queue only: latest value per display+control

    /// The DDC service for a display, found by matching the monitor's EDID identity in the I/O registry.
    private func service(for display: CGDirectDisplayID) -> IOAVService? {
        if let cached = services[display] { return cached }
        let vendor = Int(CGDisplayVendorNumber(display)), model = Int(CGDisplayModelNumber(display)), serial = Int(CGDisplaySerialNumber(display))
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleCLCD2"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let framebuffer = IOIteratorNext(iterator), framebuffer != 0 {
            defer { IOObjectRelease(framebuffer) }
            let attributes = IORegistryEntryCreateCFProperty(framebuffer, "DisplayAttributes" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any]
            guard let product = attributes?["ProductAttributes"] as? [String: Any],
                  product["LegacyManufacturerID"] as? Int == vendor, product["ProductID"] as? Int == model,
                  (product["SerialNumber"] as? Int ?? 0) == serial else { continue }
            // shortcut: two identical monitors without serial numbers match the first one found; fine until someone has that setup.
            // The framebuffer "dispextN" pairs with the controller "dcpextN", which holds the DDC service.
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(framebuffer, kIOServicePlane, &parent) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(parent) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(parent, &name)
            let controller = String(cString: name).replacingOccurrences(of: "dispext", with: "dcpext")
            if let av = avService(under: controller) {
                services[display] = av
                return av
            }
        }
        return nil
    }

    private func avService(under controllerName: String) -> IOAVService? {
        var roots = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceNameMatching(controllerName), &roots) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(roots) }
        let controller = IOIteratorNext(roots)
        guard controller != 0 else { return nil }
        defer { IOObjectRelease(controller) }
        var children = io_iterator_t()
        guard IORegistryEntryCreateIterator(controller, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(children) }
        while case let entry = IOIteratorNext(children), entry != 0 {
            defer { IOObjectRelease(entry) }
            var className = [CChar](repeating: 0, count: 128)
            IOObjectGetClass(entry, &className)
            guard String(cString: className) == "DCPAVServiceProxy",
                  IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String == "External" else { continue }
            return IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue()
        }
        return nil
    }

    /// Forget cached services, e.g. after monitors are plugged or unplugged.
    func reset() {
        queue.async { self.services = [:] }
    }

    private func readNow(_ display: CGDirectDisplayID, _ vcp: VCP) -> (current: Int, max: Int)? {
        guard let av = service(for: display) else { return nil }
        // Monitors answer "busy" now and then, so a few tries are normal.
        for _ in 0..<4 {
            var request = ddcReadRequest(vcp.rawValue)
            guard IOAVServiceWriteI2C(av, 0x37, 0x51, &request, UInt32(request.count)) == KERN_SUCCESS else { usleep(60_000); continue }
            // Some monitors (a Dell U2723QE in testing) answer a single request with an empty "null" reply; a second send fixes it.
            usleep(10_000)
            _ = IOAVServiceWriteI2C(av, 0x37, 0x51, &request, UInt32(request.count))
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            if IOAVServiceReadI2C(av, 0x37, 0x51, &reply, UInt32(reply.count)) == KERN_SUCCESS, let value = ddcParseReply(reply, vcp: vcp.rawValue) {
                return value
            }
            usleep(60_000)
        }
        return nil
    }

    private func writeNow(_ display: CGDirectDisplayID, _ vcp: VCP, _ value: Int) -> Bool {
        guard let av = service(for: display) else { return false }
        for _ in 0..<3 {
            var request = ddcWriteRequest(vcp.rawValue, value)
            if IOAVServiceWriteI2C(av, 0x37, 0x51, &request, UInt32(request.count)) == KERN_SUCCESS {
                // Sent twice, like reads: a Dell U2723QE ignored single writes in testing. Repeating a set is harmless.
                usleep(10_000)
                _ = IOAVServiceWriteI2C(av, 0x37, 0x51, &request, UInt32(request.count))
                usleep(50_000) // monitors need 50 ms between commands
                return true
            }
            usleep(60_000)
        }
        return false
    }

    func read(_ display: CGDirectDisplayID, _ vcp: VCP, done: @escaping ((current: Int, max: Int)?) -> Void) {
        queue.async {
            let value = self.readNow(display, vcp)
            DispatchQueue.main.async { done(value) }
        }
    }

    /// Writes a value; when several arrive quickly (a slider drag, a held key) only the latest is sent.
    func write(_ display: CGDirectDisplayID, _ vcp: VCP, _ value: Int, done: ((Bool) -> Void)? = nil) {
        let slot = "\(display)-\(vcp.rawValue)"
        queue.async {
            let isQueued = self.pending[slot] != nil
            self.pending[slot] = value
            guard !isQueued else { return }
            self.queue.async {
                guard let latest = self.pending.removeValue(forKey: slot) else { return }
                let ok = self.writeNow(display, vcp, latest)
                if let done { DispatchQueue.main.async { done(ok) } }
            }
        }
    }
}

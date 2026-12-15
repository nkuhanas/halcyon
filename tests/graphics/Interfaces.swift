// Metadata only. Do not instantiate a display, request content or send input.
import CoreGraphics
import Foundation
import ObjectiveC
import ScreenCaptureKit

private struct Discovery: Encodable {
    var active = 0
    var extendedCandidates = 0
    var mirrored = 0
    var virtualFamilies = 0
    var available: [String: Bool] = [:]
}
private func present(_ family: AnyClass?, _ selectors: [String]) -> Bool {
    guard let family else { return false }
    return selectors.allSatisfy { class_getInstanceMethod(family, NSSelectorFromString($0)) != nil }
}

@main struct Interfaces {
    static func main() throws {
        let families: [(String, String, [String])] = [
            (
                "descriptor", "CGVirtualDisplayDescriptor",
                [
                    "setName:", "setVendorID:", "setProductID:", "setSerialNum:", "setMaxPixelsWide:",
                    "setMaxPixelsHigh:", "setSizeInMillimeters:", "setDispatchQueue:",
                    "setTerminationHandler:",
                ]
            ),
            ("mode", "CGVirtualDisplayMode", ["initWithWidth:height:refreshRate:"]),
            ("settings", "CGVirtualDisplaySettings", ["setModes:", "setHiDPI:"]),
            ("display", "CGVirtualDisplay", ["initWithDescriptor:", "applySettings:", "displayID"]),
        ]
        var result = Discovery()
        for (key, symbol, names) in families {
            let target: AnyClass? = NSClassFromString(symbol)
            if target != nil { result.virtualFamilies += 1 }
            result.available[key] = present(target, names)
            for name in names where !present(target, [name]) {
                result.available[key + "." + name] = false
            }
        }
        result.available["windowFilter"] = present(
            SCContentFilter.self, ["initWithDesktopIndependentWindow:", "pointPixelScale"])
        var displays = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(64, &displays, &count) == .success, (1..<64).contains(count)
        else { throw CocoaError(.featureUnsupported) }
        result.active = Int(count)
        for display in displays.prefix(Int(count)) {
            if CGDisplayIsInMirrorSet(display) != 0 {
                result.mirrored += 1
            } else if CGDisplayIsMain(display) == 0 && CGDisplayIsAsleep(display) == 0 {
                result.extendedCandidates += 1
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }
}

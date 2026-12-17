import ApplicationServices
import Foundation
import HalcyonUI

extension WorkspaceLayer {
    /// AppKit's custom action keys are opaque, per element. Require the
    /// complete, unambiguous pair. A stock raise is never a layer change.
    func actionKey(on element: AXUIElement, checking: () throws -> Void) rethrows -> String? {
        try checking()
        var raw: CFArray?
        guard AXUIElementCopyActionNames(element, &raw) == .success, let keys = raw as? [String],
              (2...8).contains(keys.count) else { return nil }
        var resolved: [String: String] = [:]
        for key in keys where key != kAXRaiseAction {
            try checking()
            var text: CFString?
            guard key.utf8.count <= 512,
                  AXUIElementCopyActionDescription(element, key as CFString, &text) == .success,
                  let name = text as String?, resolved.updateValue(key, forKey: name) == nil else { return nil }
        }
        guard Self.allCases.allSatisfy({ resolved[$0.action] != nil }) else { return nil }
        return resolved[action]
    }
}

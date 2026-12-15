// Compile-time SDK and collision check only. Does not register or post events.
import Carbon.HIToolbox
import Foundation

let keys = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
let flags = ["ctrl": controlKey, "alt": optionKey, "cmd": cmdKey, "shift": shiftKey]
var seen: Set<Int> = []
while let chord = readLine() {
    var parts = chord.split(separator: "-").map(String.init)
    guard let key = parts.popLast(), key.first == "f", let n = Int(key.dropFirst()),
          (13...20).contains(n), !parts.isEmpty else { fatalError("Unexpected key") }
    let mask = parts.reduce(0) { $0 | flags[$1]! }
    precondition(seen.insert(mask << 16 | keys[n - 13]).inserted)
}
precondition(seen.count == 56)
print("PASS 56 unique SDK keycode/modifier pairs, no events registered")

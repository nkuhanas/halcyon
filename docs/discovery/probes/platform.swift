// Opt-in discovery only. Read mode and control capabilities, never change them.
// Do not enumerate input devices, private network names, content or volume labels.
import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps

print("separate before NSApplication", NSScreen.screensHaveSeparateSpaces)
let app = NSApplication.shared
_ = app.setActivationPolicy(.prohibited)
print("separate after NSApplication", NSScreen.screensHaveSeparateSpaces)
for screen in NSScreen.screens {
    guard let key = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
        print("display without numeric mapping")
        continue
    }
    let id = CGDirectDisplayID(key.uint32Value)
    guard let mode = CGDisplayCopyDisplayMode(id),
          let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] else {
        print("display mode unavailable")
        continue
    }
    print(CGDisplayIsBuiltin(id) == 0 ? "external" : "built-in", "modes", modes.count,
          "refresh", mode.refreshRate, "maximum FPS", screen.maximumFramesPerSecond,
          "backing scale", screen.backingScaleFactor, "safe top", screen.safeAreaInsets.top)
}
print("preflight capture", CGPreflightScreenCaptureAccess(),
      "listen", CGPreflightListenEventAccess(), "post", CGPreflightPostEventAccess())
var systemOutput = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
var device = AudioDeviceID(kAudioObjectUnknown)
var length = UInt32(MemoryLayout<AudioDeviceID>.size)
let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &systemOutput,
                                        0, nil, &length, &device)
if status == noErr && device != kAudioObjectUnknown {
    for (name, selector) in [
        ("virtual main", kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
        ("scalar", kAudioDevicePropertyVolumeScalar),
        ("mute", kAudioDevicePropertyMute),
    ] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                                mElement: kAudioObjectPropertyElementMain)
        var settable: DarwinBoolean = false
        let has = AudioObjectHasProperty(device, &address)
        let known = has && AudioObjectIsPropertySettable(device, &address, &settable) == noErr
        print("output", name, "present", has, "settable", known ? String(settable.boolValue) : "unknown")
    }
} else {
    print("default output unavailable")
}
if let source = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
   let list = IOPSCopyPowerSourcesList(source)?.takeRetainedValue() {
    print("power sources", CFArrayGetCount(list))
}
print("thermal state readable", ProcessInfo.processInfo.thermalState.rawValue >= 0)

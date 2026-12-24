"""Verified on-demand app. No login job, live probes or permission requests."""
from pathlib import Path
import plistlib

import bundle_release as bundle
from bundle_release import SEAL
from personal_release import CAPTURE, MacHost, require, run

BINARY = Path("Contents/MacOS/halcyon-capture")


def info():
    return plistlib.dumps({
        "CFBundleName": "Halcyon Capture", "CFBundleDisplayName": "Halcyon Capture",
        "CFBundleExecutable": BINARY.name, "CFBundleIdentifier": CAPTURE,
        "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1", "LSMinimumSystemVersion": "26.0",
        "LSUIElement": True, "NSHighResolutionCapable": True,
        "NSScreenCaptureUsageDescription": "Save the display, window or region you choose.",
        "NSAudioCaptureUsageDescription": "Include Mac audio in clips, and in recordings when you turn it on.",
        "NSMicrophoneUsageDescription": "Include your voice in clips when you choose Add mic.",
    })


class CaptureHost(MacHost):
    identifier = CAPTURE

    def preflight(self, binary):
        require(run(str(binary), "--help").stdout.startswith(b"Halcyon Capture\n"), "Invalid capture entry point")


class Install(bundle.Install):
    name = "Capture"
    binary = BINARY
    info = staticmethod(info)

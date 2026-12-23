"""On-demand editor. It declares no document types, so installing it never changes what opens a file."""
from pathlib import Path
import plistlib

import bundle_release as bundle
from personal_release import MEDIA, MacHost, require, run


class Host(MacHost):
    identifier = MEDIA

    def preflight(self, binary):
        require(run(str(binary), "--help").stdout.startswith(b"Halcyon Media\n"), "Invalid Media entry point")


class Install(bundle.Install):
    name = "Media"
    binary = Path("Contents/MacOS/halcyon-media")

    def info(self):
        return plistlib.dumps({
            "CFBundleName": "Halcyon Media", "CFBundleDisplayName": "Halcyon Media",
            "CFBundleExecutable": self.binary.name, "CFBundleIdentifier": MEDIA,
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "26.0", "NSHighResolutionCapable": True, "NSPrincipalClass": "NSApplication",
        })

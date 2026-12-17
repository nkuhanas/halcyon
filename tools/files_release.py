"""On-demand directory handler. Installation alone never claims a default."""
from pathlib import Path
import plistlib

import bundle_release as bundle
from personal_release import FILES, MacHost, require, run


class Host(MacHost):
    identifier = FILES

    def preflight(self, binary):
        require(run(str(binary), "--help").stdout.startswith(b"Halcyon Files\n"), "Invalid Files entry point")


class Install(bundle.Install):
    name = "Files"
    binary = Path("Contents/MacOS/halcyon-files")

    def info(self):
        return plistlib.dumps({
            "CFBundleName": "Halcyon Files", "CFBundleDisplayName": "Halcyon Files",
            "CFBundleExecutable": self.binary.name, "CFBundleIdentifier": FILES,
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "26.0", "LSUIElement": True, "NSHighResolutionCapable": True,
            "NSPrincipalClass": "NSApplication",
            "CFBundleDocumentTypes": [{
                "CFBundleTypeName": "Folder", "CFBundleTypeRole": "Viewer",
                "LSHandlerRank": "Alternate", "LSItemContentTypes": ["public.folder"],
            }],
            "NSServices": [{
                "NSMenuItem": {"default": "Reveal in Yazi"},
                "NSMessage": "revealInHalcyon", "NSPortName": "Halcyon Files",
                "NSSendTypes": ["public.file-url"],
            }],
        })

    def command(self, args):
        with self.exclusive():
            self.verify()
            require(args in (["status"], ["status", "--json"], ["theme"], ["folder-default"]) or
                    (len(args) in (2, 3) and args[0] in ("browse", "reveal") and args[1].startswith("/")
                     and (len(args) == 2 or args[2] == "--json")), "Invalid Files request")
        result = run(str(self.app / self.binary), *args, timeout=150 if args == ["folder-default"] else 12,
                     codes=(0, 1, 2))
        print(result.stdout.decode().strip())
        if result.returncode:
            raise SystemExit(result.returncode)

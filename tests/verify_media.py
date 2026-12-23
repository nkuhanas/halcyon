"""The editor changes only the files it is given. No screen access, upload or default handler."""
from pathlib import Path
import plistlib
import re
import subprocess as sub
import sys

if not __debug__:
    raise RuntimeError("verification requires assertions")
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import media_release
from personal_release import MEDIA

binary = Path(sys.argv[1]) / "halcyon-media"
symbols = sub.check_output(["xcrun", "nm", "-u", binary], text=True)
for name in ("_SCStream", "_SCShareableContent", "_CGPreflightScreenCaptureAccess", "_CGRequestScreenCaptureAccess",
             "_AXUIElement", "_CGEvent", "_posix_spawn", "_system\n", "NSURLSession", "_listen", "_LSSetDefault"):
    assert name not in symbols, name
info = plistlib.loads(media_release.Install(Path("/fixture"), None).info())
assert info["CFBundleIdentifier"] == MEDIA and "LSUIElement" not in info
assert {kind["LSHandlerRank"] for kind in info["CFBundleDocumentTypes"]} == {"Alternate"}
source = "\n".join(p.read_text() for folder in ("apps/media", "packages/media") for p in Path(folder).glob("*.swift"))
assert not re.search(r"removeItem|trashItem|unlink\(|URLSession|setDefaultApplication|CGRequest", source)
assert "ThemeSelection(" in source and "CaptureFiles(beside: file, .edited)" in source
# Without `_ =` this resolves to the overload that neither waits nor reports a failure.
assert "_ = try await NSWorkspace.shared.open([file], withApplicationAt: app" in Path("apps/capture/Controller.swift").read_text()
assert sub.check_output([binary, "--help"]).startswith(b"Halcyon Media\n")
assert sub.run([binary, "/fixture.png"], capture_output=True, timeout=5).returncode == 64
print("PASS · no screen access, network, deletion or file handler")

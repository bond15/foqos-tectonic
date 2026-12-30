"""Check the actual app metadata and linked SDK before creating a device IPA."""
import os, pathlib, plistlib, re, subprocess, sys

app = pathlib.Path(sys.argv[1])
info = plistlib.loads((app / "Info.plist").read_bytes())
sdk = os.environ["DUOTEX_SDK"]
linked = subprocess.check_output(["xcrun", "vtool", "-show-build", str(app / "DuoTeX")], text=True)
print(info["DTSDKName"], info["DTXcodeBuild"], info["CFBundleVersion"], linked)
assert tuple(map(int, sdk.split("."))) >= (27, 3)
assert info["DTSDKName"] == "iphoneos" + sdk
assert re.search(r"\bsdk\s+" + re.escape(sdk) + r"(?:\.0)?\b", linked)
assert 1 in info["UIDeviceFamily"] and not info.get("UIRequiresFullScreen")
assert info.get("UIFileSharingEnabled") and info.get("LSSupportsOpeningDocumentsInPlace")
assert all("UIInterfaceOrientation" + o in info["UISupportedInterfaceOrientations"]
           for o in ["Portrait", "LandscapeLeft", "LandscapeRight"])

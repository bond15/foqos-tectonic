"""Choose the newest installed stable Xcode and refuse a legacy Duo build."""
import os, pathlib, plistlib, re, subprocess

candidates = {}
for path in pathlib.Path("/Applications").glob("Xcode*.app"):
    # 27C47 shipped publicly. Some runners still name its directory RC.
    with (path / "Contents/version.plist").open("rb") as file:
        info = plistlib.load(file)
    version = info["CFBundleShortVersionString"]
    if info.get("ProductBuildVersion") != "27C47" and re.search(
        r"beta|candidate|preview|_rc", path.resolve().name, re.I
    ):
        continue
    if re.fullmatch(r"\d+(\.\d+)*", version):
        candidates[tuple(map(int, version.split(".")))] = path
version = max(candidates)
developer = candidates[version] / "Contents/Developer"
os.environ["DEVELOPER_DIR"] = str(developer)
sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True).strip()
print("Selected", developer, "with iOS", sdk)
if tuple(map(int, sdk.split("."))) < (27, 3):
    raise SystemExit("DuoTeX requires the iOS 27.3 SDK or later")
with open(os.environ["GITHUB_ENV"], "a") as out:
    print(f"DEVELOPER_DIR={developer}", file=out)
    print(f"DUOTEX_SDK={sdk}", file=out)

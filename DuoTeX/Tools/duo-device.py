"""Locate the newest installed iPhone Duo simulator, never substitute another model."""
import json
import re
import subprocess

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
devices = []
for runtime, group in data["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if match:
        for device in group:
            if device["name"] == "iPhone Duo" and device["isAvailable"]:
                devices.append((tuple(map(int, match.groups())), device["udid"]))
if not devices:
    raise SystemExit("iPhone Duo simulator not installed")
print(max(devices)[1])

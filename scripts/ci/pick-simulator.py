#!/usr/bin/env python3
"""Выбирает доступный симулятор iPhone с самой новой iOS (предпочтительно iPhone 16 Pro / 16 / 15 Pro)."""
import json
import subprocess
import sys

PREFERRED = ["iPhone 16 Pro", "iPhone 16", "iPhone 15 Pro", "iPhone 15"]

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
candidates = []
for runtime, devices in data["devices"].items():
    if ".iOS-" not in runtime:
        continue
    version = tuple(int(part) for part in runtime.split(".iOS-")[1].split("-") if part.isdigit())
    for device in devices:
        name = device["name"]
        if not name.startswith("iPhone") or not device.get("isAvailable", True):
            continue
        rank = PREFERRED.index(name) if name in PREFERRED else len(PREFERRED)
        candidates.append((version, -rank, device["udid"], name))
if not candidates:
    sys.exit("Нет доступных симуляторов iPhone")
version, _, udid, name = max(candidates)
print(f"{name} · iOS {'.'.join(map(str, version))}", file=sys.stderr)
print(udid)

#!/usr/bin/env python3
"""Gate a successful UI job on screenshots for every required screen."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
pngs = list(root.rglob("*.png"))
if not pngs:
    raise SystemExit("No XCUITest screenshot attachments exported")
manifests = [json.loads(path.read_text()) for path in root.rglob("*.json")]


def attachment_records(value):
    if isinstance(value, list):
        for item in value:
            yield from attachment_records(item)
    elif isinstance(value, dict):
        # Each exported attachment record names both the human-readable screen
        # and its actual exported file. Do not accept a name elsewhere in JSON.
        strings = [v for v in value.values() if isinstance(v, str)]
        files = [v for v in strings if v.lower().endswith(".png")]
        if files:
            existing = [path for path in pngs if path.name in {Path(f).name for f in files}]
            if any(path.read_bytes().startswith(b"\x89PNG\r\n\x1a\n") for path in existing):
                yield "\n".join(strings)
        for child in value.values():
            if isinstance(child, (dict, list)):
                yield from attachment_records(child)


names = "\n".join(record for value in manifests for record in attachment_records(value))
required = [
    "login-welcome-google", "login-google-browser", "login-google-complete",
    "login-apple-browser", "login-apple-complete", "login-email-form",
    "login-email-filled-keyboard", "login-email-complete",
]
required += [f"{screen}-{style}" for style in ["light", "dark"] for screen in [
    "accounts", "accounts-scrolled", "chat-bubbles", "chat-input-keyboard-send",
    "chat-sent", "attachments-grid",
]]
missing = [name for name in required if name not in names]
if missing:
    raise SystemExit("Missing named screenshots: " + ", ".join(missing))
summary = {"required_screens": required, "exported_png_count": len(pngs)}
(root.parent / "screenshots-verified.json").write_text(json.dumps(summary, indent=2) + "\n")
print(f"Verified {len(required)} required screens; exported {len(pngs)} PNG attachments")

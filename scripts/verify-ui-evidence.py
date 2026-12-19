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
                yield strings, {path.name for path in existing}
        for child in value.values():
            if isinstance(child, (dict, list)):
                yield from attachment_records(child)


records = [record for value in manifests for record in attachment_records(value)]
required = [
    "login-welcome-google", "login-google-browser", "login-google-complete",
    "login-apple-browser", "login-apple-complete", "login-email-form",
    "login-email-filled-keyboard", "login-email-complete",
    "login-email-pending-single-submit", "login-email-single-submit-failed",
    "login-email-single-submit-retry", "login-email-single-submit-complete",
    "login-email-session-pending", "login-email-session-timeout",
    "login-email-session-retry", "login-email-session-cancelled",
    "login-oauth-timeout-pending", "login-oauth-timeout-expired",
    "login-oauth-timeout-retry", "login-oauth-timeout-complete",
    "reauth-quota-expired", "reauth-quota-preserved", "reauth-quota-refreshed", "reauth-quota-sent",
    "pending-live-before-termination", "pending-reopened-uncertain", "pending-recovery-sheet",
    "pending-preflight-unavailable", "pending-server-confirmed", "pending-retry-complete",
    "pending-preflight-no-updates", "pending-preflight-malformed-history",
    "session-response-unconfirmed", "session-response-recovered-quota",
    "session-response-recovered-account", "session-response-recovered-send",
    "status-cookie-renewed-first", "status-cookie-renewed-second", "status-cookie-renewed-send",
]
required += [f"{screen}-{style}" for style in ["light", "dark"] for screen in [
    "accounts", "accounts-scrolled", "chat-bubbles", "chat-input-keyboard-send",
    "chat-sent", "attachments-grid", "account-info", "chat-generating-stop",
    "chat-stopped", "chat-sync-failure", "chat-sync-dismissed", "chat-title-long", "chat-multiline",
]]
required += [f"{screen}-{style}" for style in ["light", "dark"] for screen in [
    "tabs-glass-chats", "tabs-glass-scrolled", "tabs-glass-settings", "login-expired-recovered",
]]
required += [f"refresh-{phase}-{screen}" for screen in ["accounts", "chat"] for phase in ["short", "released"]]
screens = {}
for name in required:
    files = {file for strings, files in records
             if any(Path(text).name.startswith((name + "_", name + ".png")) for text in strings)
             for file in files}
    if files:
        screens[name] = sorted(files)
missing = [name for name in required if name not in screens]
if missing:
    raise SystemExit("Missing named screenshots: " + ", ".join(missing))
if len({file for files in screens.values() for file in files}) < len(required):
    raise SystemExit("Required screens must have distinct exported screenshots")
summary = {"required_screens": required, "screen_files": screens, "exported_png_count": len(pngs)}
(root.parent / "screenshots-verified.json").write_text(json.dumps(summary, indent=2) + "\n")
print(f"Verified {len(required)} required screens; exported {len(pngs)} PNG attachments")

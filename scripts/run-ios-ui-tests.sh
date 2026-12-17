#!/usr/bin/env bash
# Run genuine XCUITest taps; preserve screenshots/results even after failures.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p ios/build/ui-evidence
result="$PWD/ios/build/ui-evidence/HarkStackUI.xcresult"

simulator=$(xcrun simctl list devices available --json | python3 -c '
import json,subprocess,sys
devices=json.load(sys.stdin)["devices"]
sdk=subprocess.check_output(["xcrun","--sdk","iphonesimulator","--show-sdk-version"],text=True).strip()
sdk_version=tuple(map(int,sdk.split(".")[:2]))
candidates=[d for runtime,items in devices.items() if ".iOS-" in runtime
            and tuple(map(int,runtime.split("iOS-")[-1].split("-")[:2]))<=sdk_version
            for d in items if d.get("isAvailable") and "iPhone" in d["name"]]
candidates.sort(key=lambda d:("Pro Max" not in d["name"], d["name"]))
if not candidates: raise SystemExit("No available iPhone simulator")
print(candidates[0]["udid"])
')
echo "UI Simulator: $simulator"
# Set before boot so focus brings up the software keyboard.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
if ! xcrun simctl boot "$simulator"; then
  xcrun simctl list devices booted --json | python3 -c '
import json,sys
assert any(d["udid"]==sys.argv[1] for items in json.load(sys.stdin)["devices"].values() for d in items)
' "$simulator"
fi
xcrun simctl bootstatus "$simulator" -b
xcrun simctl status_bar "$simulator" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100

# ASWebAuthenticationSession requires an HTTPS start URL. Trust this run's
# temporary CA in this simulator only; private keys never enter the artifact.
auth_certificate_directory=$(mktemp -d "${TMPDIR:-/tmp}/hark-ui-auth.XXXXXX")
auth_server_pid=
cleanup_auth_fixture() {
  if [ -n "$auth_server_pid" ]; then kill "$auth_server_pid" 2>/dev/null || true; fi
  rm -rf "$auth_certificate_directory"
}
trap cleanup_auth_fixture EXIT
bash scripts/create-ui-auth-certificates.sh "$auth_certificate_directory"
xcrun simctl keychain "$simulator" add-root-cert "$auth_certificate_directory/root.pem"
python3 scripts/ui-test-auth-server.py \
  --certificate "$auth_certificate_directory/server.pem" \
  --private-key "$auth_certificate_directory/server.key" \
  >ios/build/ui-evidence/auth-server.log 2>&1 &
auth_server_pid=$!
python3 - "$auth_certificate_directory/root.pem" <<'PY'
import ssl, sys, time, urllib.request
context = ssl.create_default_context(cafile=sys.argv[1])
for attempt in range(30):
    try:
        with urllib.request.urlopen('https://127.0.0.1:8765/oauth/google?nonce=pkce.ready',
                                    context=context, timeout=1) as response:
            assert response.status == 200
        break
    except OSError:
        time.sleep(0.1)
else:
    raise SystemExit('Local UI authentication fixture did not start')
PY

set +e
xcodebuild -project ios/HarkStack.xcodeproj -scheme HarkStackUI \
  -configuration Debug -destination "platform=iOS Simulator,id=$simulator" \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  -resultBundlePath "$result" \
  CODE_SIGNING_ALLOWED=NO IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  test 2>&1 | tee ios/build/ui-evidence/xcodebuild.log
test_status=${PIPESTATUS[0]}
set -e

# Keep an independent final screen if the test runner fails before attachment
# export. All earlier named screens remain in the xcresult with keepAlways.
xcrun simctl io "$simulator" screenshot ios/build/ui-evidence/simulator-final.png || true
if [ -d "$result" ]; then
  xcrun xcresulttool export attachments --path "$result" \
    --output-path ios/build/ui-evidence/screenshots || true
fi
if [ "$test_status" -ne 0 ]; then exit "$test_status"; fi
# A green run must include exported screenshots, not just an empty artifact.
python3 scripts/verify-ui-evidence.py ios/build/ui-evidence/screenshots

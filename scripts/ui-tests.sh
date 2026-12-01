#!/bin/zsh
# Runs the UI scenario suite (Examples/UITests) against both demo apps on the
# simulator, with the software keyboard up, and exports the checkpoint
# screenshots.
#
#   scripts/ui-tests.sh                          # every scenario, default device
#   scripts/ui-tests.sh -d "iPhone 16e"          # another simulator (name or UDID)
#   scripts/ui-tests.sh -o UIKitScenarioTests/test04TappingOptionCompletesParamWithOneRequest
#
# The suite lives in UIKitDemo.xcodeproj's `UITests` scheme and launches each
# demo by bundle id against a fixture /suggest server it runs in-process, so no
# API key or network is needed. SwiftUIDemo is a separate project, so it is
# built and installed here first.
#
# Output: $UI_OUT (default /tmp/aia-ui-tests)/<device>/ holds the .xcresult,
# the xcodebuild log, and screenshots/ named <host>-<checkpoint>.png.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${UI_OUT:-/tmp/aia-ui-tests}"
DEVICE="iPhone 17 Pro"
ONLY=()
while getopts "d:o:" opt; do
  case "$opt" in
    d) DEVICE="$OPTARG" ;;
    o) ONLY+=("-only-testing:AIAutocompleteUITests/$OPTARG") ;;
    *) echo "usage: $0 [-d device-name-or-udid] [-o Class/testName]..."; exit 2 ;;
  esac
done

if [[ "$DEVICE" =~ ^[0-9A-F-]{36}$ ]]; then
  UDID="$DEVICE"
else
  # The newest runtime's device of that name: simctl lists runtimes oldest
  # first, so the last match wins.
  UDID=$(xcrun simctl list devices available | grep -F "    $DEVICE (" | tail -1 | grep -oE '[0-9A-F-]{36}' || true)
fi
[[ -n "${UDID:-}" ]] || { echo "no available simulator named '$DEVICE'"; exit 1; }

SLUG="${DEVICE// /-}"
RUN="$OUT/$SLUG"
DD="$OUT/derived-data"
mkdir -p "$RUN"
rm -rf "$RUN/result.xcresult" "$RUN/screenshots"

# A connected hardware keyboard suppresses the on-screen one, and the scenarios
# type by tapping its keys. The Simulator app reads this default at launch.
if [[ "$(defaults read com.apple.iphonesimulator ConnectHardwareKeyboard 2>/dev/null || echo 1)" != "0" ]]; then
  defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
  echo "== disabled the simulator's hardware keyboard; restart Simulator.app if it is already open =="
fi

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null

cd "$REPO"
echo "== building SwiftUIDemo for $DEVICE ($UDID) =="
xcodebuild build -workspace AIAutocompleteKit.xcworkspace -scheme SwiftUIDemo \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD/swiftui" \
  CODE_SIGNING_ALLOWED=NO -quiet
xcrun simctl install "$UDID" "$DD/swiftui/Build/Products/Debug-iphonesimulator/SwiftUIDemo.app"

echo "== running UI scenarios =="
set +e
xcodebuild test -project Examples/UIKitDemo/UIKitDemo.xcodeproj -scheme UITests \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD/uitests" \
  -resultBundlePath "$RUN/result.xcresult" -parallel-testing-enabled NO \
  "${ONLY[@]}" > "$RUN/xcodebuild.log" 2>&1
STATUS=$?
set -e

grep -E "error:|Test Case.*(passed|failed|skipped)|Executed [0-9]+ tests" "$RUN/xcodebuild.log" \
  | sed -e 's/-\[AIAutocompleteUITests\.//' -e 's/\]//' | cut -c1-400 || true

# Screenshots come out under UUID names; rename them to their checkpoint names.
xcrun xcresulttool export attachments --path "$RUN/result.xcresult" --output-path "$RUN/attachments" >/dev/null 2>&1 || true
if [[ -f "$RUN/attachments/manifest.json" ]]; then
  python3 - "$RUN" <<'PYTHON'
import json, os, re, shutil, sys
run = sys.argv[1]
src, dst = os.path.join(run, "attachments"), os.path.join(run, "screenshots")
os.makedirs(dst, exist_ok=True)
for test in json.load(open(os.path.join(src, "manifest.json"))):
    name = re.sub(r"\(\)$", "", test.get("testIdentifier", "").split("/")[-1])
    for item in test.get("attachments", []):
        exported = item.get("exportedFileName", "")
        if not exported.endswith(".png"):
            continue
        label = re.sub(r"_\d+_[0-9A-F-]{36}\.png$", "", item.get("suggestedHumanReadableName", exported))
        shutil.copy(os.path.join(src, exported), os.path.join(dst, f"{name}__{label}.png"))
shutil.rmtree(src)
PYTHON
  echo "== screenshots: $RUN/screenshots =="
fi

echo "== result bundle: $RUN/result.xcresult (exit $STATUS) =="
exit $STATUS

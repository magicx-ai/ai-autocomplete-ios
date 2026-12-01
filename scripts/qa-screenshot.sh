#!/bin/zsh
# Visual-QA screenshot runner for the SwiftUIDemo QA harness (QAHarnessScreen).
#
# Builds SwiftUIDemo, launches it in a simulator with `-QAScenario <name>`, and
# saves a screenshot per scenario. Requires scripts/qa-mock-server.py to be
# running on 127.0.0.1:8999 (scenario content lives there).
#
#   python3 scripts/qa-mock-server.py &          # once
#   scripts/qa-screenshot.sh                     # build + all scenarios
#   scripts/qa-screenshot.sh --skip-build wrap   # rerun one, no rebuild
#
# Env overrides: QA_UDID (simulator UDID; default: first booted, else first
# available iPhone), QA_OUT (screenshot dir; default /tmp/aia-qa).
set -e
BUNDLE="com.magicx.autocomplete.SwiftUIDemo"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${QA_OUT:-/tmp/aia-qa}"
DD="$OUT/derived-data"
mkdir -p "$OUT"

UDID="${QA_UDID:-}"
if [[ -z "$UDID" ]]; then
  UDID=$(xcrun simctl list devices booted | grep -m1 -oE '[0-9A-F-]{36}' || true)
fi
if [[ -z "$UDID" ]]; then
  UDID=$(xcrun simctl list devices available | grep iPhone | grep -m1 -oE '[0-9A-F-]{36}' || true)
fi
[[ -n "$UDID" ]] || { echo "no simulator found; set QA_UDID"; exit 1; }

SKIP_BUILD=0
if [[ "$1" == "--skip-build" ]]; then SKIP_BUILD=1; shift; fi
SCENARIOS=("$@")
# A `-bold` / `-none` / `-hlbold` suffix reruns a scenario with that completed-param emphasis
# (QAHarnessScreen strips it before it reaches the mock server).
[[ ${#SCENARIOS[@]} -eq 0 ]] && SCENARIOS=(adjacent wrap adjacent-bold wrap-bold adjacent-none)

if [[ $SKIP_BUILD -eq 0 ]]; then
  echo "== building SwiftUIDemo =="
  cd "$REPO"
  xcodebuild build -workspace AIAutocompleteKit.xcworkspace -scheme SwiftUIDemo \
    -destination "id=$UDID" -derivedDataPath "$DD" -quiet
fi

APP="$DD/Build/Products/Debug-iphonesimulator/SwiftUIDemo.app"
[[ -d "$APP" ]] || { echo "app not found: $APP"; exit 1; }

xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"

# `+`-separated flags after the scenario name (e.g. adjacent-bold+reedit+focus):
#   +reedit  re-edit the middle completed param after seeding
#   +focus   report the input focused (exercises the dropdown's focus gate)
#   +append  type "zz" at the first completed param's trailing boundary
# `noopts*` scenarios seed zero selections (their pill has nothing to select).
for sc in "${SCENARIOS[@]}"; do
  echo "== scenario: $sc =="
  REEDIT=0; FOCUS=0; APPEND=0; CARETIN=0; BACKSPACE=0
  BASE="${sc%%+*}"
  [[ "$sc" == *"+reedit"* ]] && REEDIT=1
  [[ "$sc" == *"+focus"* ]] && FOCUS=1
  [[ "$sc" == *"+append"* ]] && APPEND=1
  [[ "$sc" == *"+caretin"* ]] && CARETIN=1
  [[ "$sc" == *"+backspace"* ]] && BACKSPACE=1
  SEL=3
  [[ "$BASE" == noopts* || "$BASE" == emptypill* ]] && SEL=0
  [[ "$BASE" == many* ]] && SEL=8
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE" -QAScenario "$BASE" \
    -QASelections "$SEL" -QAReEdit "$REEDIT" -QAFocus "$FOCUS" -QAAppend "$APPEND" -QACaretIn "$CARETIN" -QABackspace "$BACKSPACE"
  sleep 9   # startup + initial fetch + selections (~500ms animation each) + final fetch
  xcrun simctl io "$UDID" screenshot "$OUT/qa-$sc.png"
  echo "saved $OUT/qa-$sc.png"
done

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
# removePersistentDomain leaves empty plists behind (and a failed precondition skips it), so delete
# this run's test domains on every exit. Another run's domains stay.
cleanup() {
  rm -f ~/Library/Preferences/org.disbar.tests.$$.plist
  if [[ -s "$tmp/pid" ]]; then
    local prefs=org.disbar.fixture.$(<"$tmp/pid")
    rm -f ~/Library/Preferences/"$prefs".plist ~/Library/Preferences/"$prefs".*.plist \
      ~/Library/Preferences/ByHost/"$prefs".*.plist
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
# Keep test-only access to the private budget out of the app.
cat Sources/MenuBarIcon/ControlCenterMenuBarHider.swift Tests/MenuBarPacing.swift > "$tmp/Hider.swift"
swiftc -D DISBAR_TEST -parse-as-library "$tmp/Hider.swift" Sources/MenuBarIcon/{ContainerPreferences,ControlCenterAllowlist,IconExpectation,IconInterceptor,MenuBarPacing,RestartMonitor}.swift \
  Sources/LiveActivity/{LiveActivityLogWatcher,LogEvent,WakeSignals,LiveActivityClientWatcher,DisplayInUseStateObserver,ProtectionOverrideManager,DetectedClient,LiveActivityMode}.swift \
  Sources/App/{FileAccess,OnlyTarget,Indicator,IndicatorAudience,TrustStore}.swift -o "$tmp/org.disbar.tests.$$"
# The fixture domains are named after the test's PID, which exec keeps.
sh -c 'echo $$ > "$1" && exec "$2"' sh "$tmp/pid" "$tmp/org.disbar.tests.$$"

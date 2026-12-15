#!/bin/bash
# Rebuilds CokacRecorder.app and starts it with a fresh Screen Recording permission:
#   quit → build → register with Launch Services → reset the permission → open.
#
#   scripts/run.sh
#
# Why the reset: build-app.sh signs ad-hoc, so every build has a new signature and
# the permission granted to the previous build no longer applies (System Settings
# still shows CokacRecorder as allowed). Not needed once you build with a stable
# SIGN_IDENTITY — pass KEEP_PERMISSION=1 then.
# After it opens: menu "녹화 시작" → "Open System Settings" → turn CokacRecorder on → "Quit & Reopen".
# With the key display on, Input Monitoring is asked for again too (설정 › 녹화 › 키 입력 표시).
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="com.cokac.CokacRecorder"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

pkill -x CokacRecorder || true
pkill -x QuickRecord || true   # builds from before the rename
scripts/build-app.sh

# The project moves between folders, so builds of it can be left elsewhere with the same
# bundle id. Launch Services may then open one of those ("Quit & Reopen" goes by bundle
# id), and that build has no permission. Unregister every other copy (files are kept),
# then register this build.
THIS_APP="$(cd build/CokacRecorder.app && pwd -P)"
while IFS= read -r other; do
  [[ -z "$other" || ! -d "$other" ]] && continue
  other_real="$(cd "$other" && pwd -P)"
  if [[ "$other_real" != "$THIS_APP" ]]; then
    "$LSREGISTER" -u "$other_real" 2>/dev/null && echo "Unregistered other copy: $other_real"
  fi
done < <(mdfind "kMDItemCFBundleIdentifier == '$BUNDLE_ID'" 2>/dev/null)
"$LSREGISTER" -f "$THIS_APP"

if [[ "${KEEP_PERMISSION:-0}" != "1" ]]; then
  tccutil reset ScreenCapture "$BUNDLE_ID" || echo "(no Screen Recording permission to reset)"
  tccutil reset ListenEvent "$BUNDLE_ID" || echo "(no Input Monitoring permission to reset)"
fi

open build/CokacRecorder.app
echo "Opened build/CokacRecorder.app"

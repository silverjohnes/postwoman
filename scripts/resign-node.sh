#!/usr/bin/env bash
# Restores the signature of the bundled node helper (and re-seals the app) in an already built Postwoman.app.
# Why: Xcode Archive / Export re-signs nested code with the APP's entitlements, so Contents/Helpers/node loses
# `com.apple.security.inherit` and `allow-jit` and crashes at once (SIGTRAP in libsecinit / "Unable to get bundle identifier").
# Usage: bash scripts/resign-node.sh /path/to/Postwoman.app [codesign identity]
#   the identity is taken from the current signature of the app when omitted (ad-hoc app → "-").
# Note: re-signing invalidates a notarization ticket; notarize again afterwards if the app is distributed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?path to Postwoman.app}"
SIGN="${2:-}"
if [[ -z "$SIGN" ]]; then
  SIGN="$(codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/{print $2; exit}' || true)"
  [[ -z "$SIGN" ]] && SIGN="-"
fi
TS="--timestamp"; [[ "$SIGN" == "-" ]] && TS="--timestamp=none"
echo "▸ identity: ${SIGN/#-/ad-hoc}"
codesign --force --options runtime "$TS" --entitlements "$ROOT/Resources/Node.entitlements" --sign "$SIGN" "$APP/Contents/Helpers/node"
# the app last: its seal covers the helper
codesign --force --options runtime "$TS" --entitlements "$ROOT/Resources/Postwoman.entitlements" --sign "$SIGN" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "✔ node signed with Node.entitlements:"
codesign -d --entitlements - "$APP/Contents/Helpers/node" 2>/dev/null | grep -E "inherit|allow-jit" || echo "  (entitlements not found!)"

#!/bin/sh
# Xcode sets SDK_NAME for the selected destination. CI passes the SDK explicitly.
set -eu
sdk=${1:-${SDK_NAME:-}}
if ! printf '%s\n' "$sdk" | grep -Eq '^iphone(os|simulator)27(\.[0-9]+)*$'; then
  echo "error: Nova Auto requires iOS SDK 27.x. Selected SDK: ${sdk:-unknown}. Select Xcode 27." >&2
  exit 1
fi
echo "Nova Auto SDK: $sdk"

#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Wrapper used inside devcontainer to avoid stale/missing linux plugin symlinks.
bash .devcontainer/bootstrap-linux-plugins.sh "$PWD"

extra_args=()

has_define() {
  local key="$1"
  shift
  for arg in "$@"; do
    if [[ "$arg" == --dart-define=${key}=* ]]; then
      return 0
    fi
  done
  return 1
}

if ! has_define "IPTV_DESKTOP_BACKEND" "$@"; then
  extra_args+=("--dart-define=IPTV_DESKTOP_BACKEND=media_kit")
fi

if ! has_define "IPTV_DISABLE_VIDEO_OUTPUT" "$@"; then
  extra_args+=("--dart-define=IPTV_DISABLE_VIDEO_OUTPUT=false")
fi

if ! has_define "IPTV_DISABLE_HW_ACCEL" "$@"; then
  extra_args+=("--dart-define=IPTV_DISABLE_HW_ACCEL=true")
fi

flutter_command=flutter
if command -v flutter-webos >/dev/null 2>&1; then
  webos_command="$(readlink -f "$(command -v flutter-webos)")"
  webos_flutter="$(dirname "$(dirname "$webos_command")")/flutter/bin/flutter"
  if [[ -x "$webos_flutter" ]]; then
    flutter_command="$webos_flutter"
  fi
fi

exec "$flutter_command" run -d linux --target=lib/main.dart "${extra_args[@]}" "$@"

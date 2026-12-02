#!/usr/bin/env bash
set -euo pipefail

state_dir="${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-theme"
state_file="$state_dir/image"
digest_file="$state_dir/digest"

desktop_wallpaper() {
  local key uri
  for key in picture-uri-dark picture-uri; do
    uri="$(gsettings get org.gnome.desktop.background "$key" 2>/dev/null || true)"
    uri="${uri#\'}"
    uri="${uri%\'}"
    uri="${uri#file://}"
    uri="${uri//%20/ }"
    if [[ -n $uri && -f $uri ]]; then
      realpath "$uri"
      return 0
    fi
  done
  return 1
}

sleep 1

target="$(desktop_wallpaper)" || exit 0
digest="$(sha256sum "$target" | cut -d' ' -f1)"

if [[ -f $state_file && -f $digest_file ]]; then
  if [[ "$(< "$state_file")" == "$target" && "$(< "$digest_file")" == "$digest" ]]; then
    exit 0
  fi
fi

mkdir -p "$state_dir"
printf '%s\n' "$target" > "$state_file"
printf '%s\n' "$digest" > "$digest_file"

regenerate-app-themes

if command -v gnome-accent >/dev/null; then
  gnome-accent
fi

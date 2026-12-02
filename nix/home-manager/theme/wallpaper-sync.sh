#!/usr/bin/env bash
set -euo pipefail

state_file="${XDG_CACHE_HOME:-$HOME/.cache}/wallpaper-theme/image"

uri="$(gsettings get org.gnome.desktop.background picture-uri-dark 2>/dev/null \
  || gsettings get org.gnome.desktop.background picture-uri 2>/dev/null \
  || true)"
uri="${uri#\'}"
uri="${uri%\'}"
path="${uri#file://}"
path="${path//%20/ }"

if [[ -z $path || ! -f $path ]]; then
  exit 0
fi

path="$(realpath "$path")"

if [[ -f $state_file ]]; then
  recorded="$(< "$state_file")"
  if [[ $recorded == "$path" ]]; then
    exit 0
  fi
  if [[ -f $recorded ]] && cmp -s "$recorded" "$path"; then
    exit 0
  fi
fi

wallpaper-theme "$path"

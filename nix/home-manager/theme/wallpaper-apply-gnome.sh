#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: wallpaper-apply-gnome <image>" >&2
  exit 2
fi

path="$(realpath "$1")"
uri="file://${path// /%20}"

gsettings set org.gnome.desktop.background picture-uri "$uri"
gsettings set org.gnome.desktop.background picture-uri-dark "$uri"
gsettings set org.gnome.desktop.background picture-options zoom

gnome-accent

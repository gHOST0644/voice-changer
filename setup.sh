#!/usr/bin/env bash
# Install core dependencies for the voice changer.
# This does NOT install/start/switch your audio server.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "This voice changer currently supports Linux only." >&2
  exit 1
fi

missing=()
for cmd in pactl parec pacat sox; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done

if [[ ${#missing[@]} -eq 0 ]]; then
  echo "Core commands already installed: pactl, parec, pacat, sox"
else
  echo "Missing commands: ${missing[*]}"
  if [[ "$(id -u)" -eq 0 ]]; then
    SUDO=""
  elif command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    echo "No root and no sudo. Install these packages manually: sox, pulseaudio-utils (or libpulse), python3-numpy, espeak-ng" >&2
    exit 1
  fi

  if command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update
    $SUDO apt-get install -y sox pulseaudio-utils python3-numpy espeak-ng
  elif command -v dnf >/dev/null 2>&1; then
    $SUDO dnf install -y sox pulseaudio-utils python3-numpy espeak-ng
  elif command -v pacman >/dev/null 2>&1; then
    $SUDO pacman -S --needed --noconfirm sox libpulse python-numpy espeak-ng
  else
    echo "No supported package manager found (apt-get/dnf/pacman)." >&2
    echo "Install: sox, pactl/parec/pacat from PulseAudio/PipeWire tools, python3-numpy, espeak-ng." >&2
    exit 1
  fi
fi

echo
echo "Audio server check:"
if command -v pactl >/dev/null 2>&1 && pactl info >/dev/null 2>&1; then
  pactl info | awk -F': ' '/^Server Name:/ {print "  reachable: " $2}'
else
  echo "  not reachable."
  echo "  Start PipeWire + WirePlumber (+ pipewire-pulse) or PulseAudio, then log out/in if needed."
fi

echo
echo "Self-test prerequisites:"
missing_test=()
for cmd in pipewire wireplumber pipewire-pulse; do
  command -v "$cmd" >/dev/null 2>&1 || missing_test+=("$cmd")
done
if ! command -v python3 >/dev/null 2>&1 || ! python3 -c 'import numpy' >/dev/null 2>&1; then
  missing_test+=("python3+numpy")
fi
if [[ ${#missing_test[@]} -eq 0 ]]; then
  echo "  present (run ./voice-changer.sh selftest)"
else
  echo "  missing: ${missing_test[*]}"
  echo "  ${ROOT}/voice-changer.sh still works in system mode; only --isolated/selftest need these."
fi

echo
echo "Next steps:"
echo "  cd $ROOT"
echo "  ./voice-changer.sh mics"
echo "  ./voice-changer.sh start female"

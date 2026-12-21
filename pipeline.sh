#!/usr/bin/env bash
# Live audio pipeline: real microphone -> sox effects -> VoiceBus sink
# Usage: pipeline.sh <preset> <input-source> [latency-ms]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS="$ROOT/.tools"
if [[ -d "$TOOLS/usr/bin" ]]; then
  export PATH="$TOOLS/usr/bin:$PATH"
  export LD_LIBRARY_PATH="$TOOLS/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

PRESET="${1:?preset required}"
INPUT="${2:?input source required}"
LATENCY="${3:-40}"

# shellcheck disable=SC2207
FX=($(awk -F'\t' -v p="$PRESET" '!/^[[:space:]]*#/ && $1 == p {sub(/^[^\t]*\t+/, ""); print; exit}' "$ROOT/presets.conf"))
if [[ ${#FX[@]} -eq 0 ]]; then
  echo "Unknown preset: $PRESET" >&2
  exit 1
fi

exec 2>&1
parec --raw --device="$INPUT" --rate=48000 --channels=1 --format=s16le \
      --latency-msec="$LATENCY" \
  | sox --buffer 2048 -t s16 -r 48000 -c 1 - \
        -t s16 -r 48000 -c 1 - "${FX[@]}" \
  | pacat --raw --playback --device=VoiceBus --rate=48000 --channels=1 \
          --format=s16le --latency-msec="$LATENCY"

#!/usr/bin/env bash
# Voice changer controller for PipeWire/PulseAudio.
#
#   system mode (default): use the running desktop audio server.
#   --isolated:            run a private PipeWire server inside this checkout
#                          (useful in containers / on machines with no sound card).
#
# Commands:
#   list                          Show presets.
#   devices [--isolated]          Show audio sources and sinks.
#   mics [--isolated]             Show physical microphones with descriptions.
#   start <preset> [--input SRC|external] [--latency MS] [--isolated]
#   stop [--isolated]
#   status [--isolated]
#   offline <preset> <in> <out>   Process an audio file without a live mic.
#   selftest                      End-to-end test using a private audio server.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS="$ROOT/.tools"
PRESETS="$ROOT/presets.conf"
STATE_ROOT="$ROOT/.state"

# Optional bundled user-space tools (used by the no-root Kali/Debian setup).
# On a normal Linux install, the system packages from setup.sh are used instead.
if [[ -d "$TOOLS/usr/bin" ]]; then
  export PATH="$TOOLS/usr/bin:$PATH"
  export LD_LIBRARY_PATH="$TOOLS/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  export ESPEAK_DATA_PATH="$TOOLS/usr/lib/x86_64-linux-gnu"
fi

die() { echo "error: $*" >&2; exit 1; }

usage() {
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
}

preset_fx() {
  awk -F'\t' -v p="$1" '!/^[[:space:]]*#/ && $1 == p {sub(/^[^\t]*\t+/, ""); print; exit}' "$PRESETS"
}

configure_mode() {
  MODE="$1"
  STATE_DIR="$STATE_ROOT/$MODE"
  mkdir -p "$STATE_DIR"
  PIDFILE="$STATE_DIR/pipeline.pid"
  case "$MODE" in
    system)
      export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      ;;
    isolated|lab)
      # Keep this path short: PipeWire socket paths must stay under 108 bytes.
      if [[ "$MODE" == isolated ]]; then
        export XDG_RUNTIME_DIR="$ROOT/.r/i"
      else
        export XDG_RUNTIME_DIR="$ROOT/.r/l"
      fi
      ;;
    *)
      die "bad mode: $MODE"
      ;;
  esac
}

audio_up() { pactl info >/dev/null 2>&1; }

start_private_audio() {
  mkdir -m 700 -p "$XDG_RUNTIME_DIR"
  if audio_up; then
    return 0
  fi

  if [[ ! -f "$STATE_DIR/dbus.address" ]]; then
    if command -v dbus-launch >/dev/null 2>&1; then
      eval "$(dbus-launch --sh-syntax)"
      echo "${DBUS_SESSION_BUS_ADDRESS:-}" > "$STATE_DIR/dbus.address"
      echo "${DBUS_SESSION_BUS_PID:-}" > "$STATE_DIR/dbus.pid"
    fi
  else
    export DBUS_SESSION_BUS_ADDRESS="$(cat "$STATE_DIR/dbus.address")"
  fi

  if [[ ! -f "$STATE_DIR/pipewire.pid" ]] || ! kill -0 "$(cat "$STATE_DIR/pipewire.pid")" 2>/dev/null; then
    setsid pipewire > "$STATE_DIR/pipewire.log" 2>&1 &
    echo $! > "$STATE_DIR/pipewire.pid"
  fi
  sleep 0.6

  if [[ ! -f "$STATE_DIR/wireplumber.pid" ]] || ! kill -0 "$(cat "$STATE_DIR/wireplumber.pid")" 2>/dev/null; then
    setsid wireplumber > "$STATE_DIR/wireplumber.log" 2>&1 &
    echo $! > "$STATE_DIR/wireplumber.pid"
  fi
  sleep 0.6

  if [[ ! -f "$STATE_DIR/pipewire-pulse.pid" ]] || ! kill -0 "$(cat "$STATE_DIR/pipewire-pulse.pid")" 2>/dev/null; then
    setsid pipewire-pulse > "$STATE_DIR/pipewire-pulse.log" 2>&1 &
    echo $! > "$STATE_DIR/pipewire-pulse.pid"
  fi

  for _ in $(seq 1 40); do
    audio_up && return 0
    sleep 0.15
  done
  echo "--- pipewire log ---" >&2
  tail -10 "$STATE_DIR/pipewire.log" >&2 2>/dev/null || true
  die "private PipeWire server did not start"
}

stop_private_audio() {
  for f in pipewire-pulse wireplumber pipewire; do
    if [[ -f "$STATE_DIR/$f.pid" ]]; then
      pid="$(cat "$STATE_DIR/$f.pid")"
      kill "$pid" 2>/dev/null || true
      rm -f "$STATE_DIR/$f.pid"
    fi
  done
  if [[ -f "$STATE_DIR/dbus.pid" ]]; then
    kill "$(cat "$STATE_DIR/dbus.pid")" 2>/dev/null || true
    rm -f "$STATE_DIR/dbus.pid" "$STATE_DIR/dbus.address"
  fi
}

create_virtual_devices() {
  if pactl list short sources 2>/dev/null | awk '{print $2}' | grep -qx VirtualMic; then
    echo "VirtualMic already exists; reusing it"
    return 0
  fi
  pactl load-module module-null-sink sink_name=VoiceBus \
    sink_properties=device.description=VoiceBus > "$STATE_DIR/null_sink.id" \
    || die "could not create VoiceBus sink"
  pactl load-module module-remap-source master=VoiceBus.monitor \
    source_name=VirtualMic source_properties=device.description=VirtualMic \
    > "$STATE_DIR/remap.id" \
    || die "could not create VirtualMic source"
  echo "Created virtual output 'VoiceBus' and virtual microphone 'VirtualMic'"
}

unload_virtual_devices() {
  local f id
  for f in remap.id null_sink.id; do
    if [[ -s "$STATE_DIR/$f" ]]; then
      pactl unload-module "$(cat "$STATE_DIR/$f")" 2>/dev/null || true
      rm -f "$STATE_DIR/$f"
    fi
  done
  # Also clean up modules left behind by an earlier run whose state file is gone.
  for id in $(pactl list short modules 2>/dev/null | awk '/sink_name=VoiceBus|source_name=VirtualMic/ {print $1}'); do
    pactl unload-module "$id" 2>/dev/null || true
  done
}

pipeline_pids() {
  {
    if [[ -s "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      cat "$PIDFILE"
    fi
    pgrep -f "bash $ROOT/pipeline\.sh" 2>/dev/null || true
  } | sort -u
}

pipeline_running() {
  [[ -n "$(pipeline_pids)" ]]
}

start_pipeline() {
  local preset="$1" input="$2" latency="${3:-40}"
  if pipeline_running; then
    die "pipeline already running (pid $(pipeline_pids | head -1)); run stop first"
  fi
  [[ -n "$(preset_fx "$preset")" ]] || die "unknown preset '$preset' (try: list)"
  pactl list short sources | awk '{print $2}' | grep -qx "$input" \
    || die "input source '$input' not found (try: devices)"
  case "$input" in
    VirtualMic|VoiceBus.monitor|VoiceBus)
      die "refusing to use '$input' as input (feedback loop)"
      ;;
  esac
  nohup setsid "$ROOT/pipeline.sh" "$preset" "$input" "$latency" \
    >> "$STATE_DIR/pipeline.log" 2>&1 &
  echo $! > "$PIDFILE"
  sleep 0.5
  if ! pipeline_running; then
    tail -10 "$STATE_DIR/pipeline.log" >&2 || true
    die "pipeline exited immediately"
  fi
  echo "Pipeline running (pid $(cat "$PIDFILE")): $input -> [$preset] -> VoiceBus"
  echo "Select 'VirtualMic' as the microphone in your voice/chat application."
}

stop_pipeline() {
  local pid pids=()
  mapfile -t pids < <(pipeline_pids)
  if [[ ${#pids[@]} -gt 0 ]]; then
    for pid in "${pids[@]}"; do
      kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    done
    sleep 0.3
    for pid in "${pids[@]}"; do
      kill -KILL -- "-$pid" 2>/dev/null || true
    done
  fi
  rm -f "$PIDFILE"
  echo "Pipeline stopped"
}

show_devices() {
  echo "== Sinks =="
  pactl list short sinks
  echo "== Sources =="
  pactl list short sources
}

show_mics() {
  echo "Physical microphones (name | description | active port):"
  pactl list sources | awk '
    function flush() {
      if (name == "" || name ~ /\.monitor$/ || name == "VirtualMic" || name ~ /^VoiceBus/) return
      lowdesc = tolower(desc); lowport = tolower(port)
      if (lowdesc ~ /built-in/)
        tag = (lowport ~ /headset|headphone/) ? "[headset on built-in card]" : "[laptop/internal]"
      else
        tag = "[external/USB/Bluetooth]"
      printf "  %-58s %s  %s%s\n", name, desc, tag, (port != "" ? "  port=" port : "")
    }
    /^Source #/ { flush(); name=""; desc=""; port=""; next }
    /^[[:space:]]*Name: / { sub(/^[[:space:]]*Name: /, ""); name=$0 }
    /^[[:space:]]*Description: / { sub(/^[[:space:]]*Description: /, ""); desc=$0 }
    /^[[:space:]]*Active Port: / { sub(/^[[:space:]]*Active Port: /, ""); port=$0 }
    END { flush() }'
}

# First physical source that is not the laptop's built-in card.
external_source() {
  pactl list sources | awk '
    function emit() {
      if (name != "" && name !~ /\.monitor$/ && name != "VirtualMic" &&
          name !~ /^VoiceBus/ && tolower(desc) !~ /built-in/) {
        print name
        done = 1
      }
    }
    /^Source #/ { if (done) exit; emit(); name=""; desc=""; next }
    /^[[:space:]]*Name: / { sub(/^[[:space:]]*Name: /, ""); name=$0 }
    /^[[:space:]]*Description: / { sub(/^[[:space:]]*Description: /, ""); desc=$0 }
    END { if (!done) emit() }'
}

cmd_offline() {
  local preset="${1:-}" in="${2:-}" out="${3:-}"
  [[ -n "$preset" && -n "$in" && -n "$out" ]] || die "usage: offline <preset> <in> <out>"
  local fx; fx="$(preset_fx "$preset")"
  [[ -n "$fx" ]] || die "unknown preset '$preset'"
  [[ -f "$in" ]] || die "no such input file: $in"
  # shellcheck disable=SC2086
  sox "$in" "$out" $fx
  echo "Wrote $out"
}

cmd_selftest() {
  configure_mode lab
  trap 'selftest_cleanup' EXIT
  if pipeline_running; then stop_pipeline >/dev/null; fi
  unload_virtual_devices >/dev/null 2>&1 || true
  rm -rf "$XDG_RUNTIME_DIR"
  start_private_audio

  local original="$ROOT/samples/original.wav"
  local capture="$ROOT/samples/selftest-capture.wav"
  mkdir -p "$ROOT/samples"
  if [[ ! -f "$original" ]]; then
    espeak-ng -v en-us -s 150 -w "$original" \
      "This is a voice changer self test. One, two, three, four, five." >/dev/null 2>&1 \
      || die "could not synthesize test speech with espeak-ng"
  fi

  create_virtual_devices >/dev/null
  pactl load-module module-null-sink sink_name=TestIn \
    sink_properties=device.description=TestIn > "$STATE_DIR/testin.id" \
    || die "could not create TestIn sink"

  start_pipeline deep "TestIn.monitor" 40 >/dev/null
  rm -f "$capture"
  timeout 8 parec --device=VirtualMic --rate=48000 --channels=1 \
    --format=s16le --file-format=wav "$capture" 2>"$STATE_DIR/capture.log" &
  local rec_pid=$!
  sleep 1
  paplay --device=TestIn "$original" || die "playback into TestIn failed"
  sleep 1
  kill "$rec_pid" 2>/dev/null || true
  wait "$rec_pid" 2>/dev/null || true

  python3 - "$original" "$capture" <<'PY'
import sys, wave
import numpy as np

def load(path):
    with wave.open(path, "rb") as w:
        if w.getnchannels() != 1:
            raise SystemExit(f"{path}: expected mono")
        fs = w.getframerate()
        data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64)
    return fs, data / 32768.0

def centroid(fs, x):
    # Keep the loudest 3 seconds to avoid leading/trailing silence.
    n = fs
    if len(x) > n:
        energy = np.convolve(x * x, np.ones(n) / n, mode="valid")
        start = int(np.argmax(energy))
        x = x[start:start + n]
    x = x - np.mean(x)
    if np.max(np.abs(x)) < 1e-4:
        raise SystemExit("capture is silent")
    spec = np.abs(np.fft.rfft(x * np.hanning(len(x)))) ** 2
    freqs = np.fft.rfftfreq(len(x), 1.0 / fs)
    return float(np.sum(freqs * spec) / max(np.sum(spec), 1e-12))

fs_o, o = load(sys.argv[1])
fs_c, c = load(sys.argv[2])
oc, cc = centroid(fs_o, o), centroid(fs_c, c)
print(f"original: {len(o)/fs_o:.2f}s  spectral centroid {oc:7.1f} Hz")
print(f"captured: {len(c)/fs_c:.2f}s  spectral centroid {cc:7.1f} Hz")
if len(c) < fs_c:
    raise SystemExit("capture too short (routing failed?)")
if not (cc < oc * 0.95):
    raise SystemExit(f"pitch/timbre shift not detected (centroid ratio {cc/oc:.2f})")
print("SELFTEST PASS")
PY
}

selftest_cleanup() {
  [[ -n "${rec_pid:-}" ]] && kill "$rec_pid" 2>/dev/null || true
  if [[ -n "${PIDFILE:-}" ]]; then
    stop_pipeline >/dev/null 2>&1 || true
  fi
  unload_virtual_devices >/dev/null 2>&1 || true
  if [[ -s "$STATE_DIR/testin.id" ]]; then
    pactl unload-module "$(cat "$STATE_DIR/testin.id")" 2>/dev/null || true
    rm -f "$STATE_DIR/testin.id"
  fi
  stop_private_audio
}

MODE="system"
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --isolated) MODE="isolated"; shift ;;
    --lab) MODE="lab"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
set -- "${ARGS[@]}"
CMD="${1:-}"
[[ -n "$CMD" ]] || { usage; exit 1; }
shift
configure_mode "$MODE"

case "$CMD" in
  list)
    awk -F'\t' '!/^[[:space:]]*#/ && NF >= 2 {line=$0; sub(/^[^\t]*\t+/, "", line); printf "%-12s %s\n", $1, line}' "$PRESETS"
    ;;
  devices)
    if [[ "$MODE" != system ]]; then
      start_private_audio
    fi
    audio_up || die "no audio server; use --isolated for the private lab server"
    show_devices
    ;;
  mics)
    if [[ "$MODE" != system ]]; then
      start_private_audio
    fi
    audio_up || die "no audio server; use --isolated for the private lab server"
    show_mics
    ;;
  start)
    LATENCY=40
    INPUT=""
    PRESET=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --input) INPUT="${2:?--input needs a source name}"; shift 2 ;;
        --latency) LATENCY="${2:?--latency needs milliseconds}"; shift 2 ;;
        -*) die "unknown option $1" ;;
        *) [[ -z "$PRESET" ]] || die "unexpected argument: $1"; PRESET="$1"; shift ;;
      esac
    done
    [[ -n "$PRESET" ]] || die "usage: start <preset> [--input SRC] [--latency MS]"
    case "$MODE" in
      system)
        audio_up || die "no audio server running. Start PipeWire/PulseAudio, or test with --isolated."
        ;;
      *)
        start_private_audio
        ;;
    esac
    if [[ "$INPUT" == "external" ]]; then
      INPUT="$(external_source || true)"
      [[ -n "$INPUT" ]] || die "no external microphone detected; connect a USB/Bluetooth mic and run: mics"
    fi
    if [[ -z "$INPUT" ]]; then
      # Prefer a USB/Bluetooth/headset mic over the laptop's built-in mic.
      INPUT="$(external_source || true)"
      if [[ -n "$INPUT" ]]; then
        echo "Auto-selected external microphone: $INPUT"
      else
        INPUT="$(pactl get-default-source 2>/dev/null || pactl info 2>/dev/null | awk -F': ' '/Default Source/ {print $2}')"
      fi
    fi
    [[ -n "$INPUT" ]] || die "could not determine default source; pass --input"
    pactl list short sources | awk '{print $2}' | grep -qx "$INPUT" \
      || die "input source '$INPUT' not found (try: devices)"
    case "$INPUT" in
      VirtualMic|VoiceBus.monitor|VoiceBus)
        die "refusing to use '$INPUT' as input (feedback loop)"
        ;;
    esac
    if [[ "$MODE" != system && "$INPUT" == auto_null* ]]; then
      die "the private server has no hardware microphone and auto_null disappears once VoiceBus exists; use the selftest demo here, or run in system mode on a desktop with a real mic"
    fi
    create_virtual_devices
    start_pipeline "$PRESET" "$INPUT" "$LATENCY"
    ;;
  stop)
    stop_pipeline
    unload_virtual_devices
    case "$MODE" in
      system) ;;
      *) stop_private_audio ;;
    esac
    ;;
  status)
    pids="$(pipeline_pids | tr '\n' ' ')"
    if [[ -n "$pids" ]]; then
      echo "pipeline: running (pid ${pids})"
      for p in $pids; do
        ps -o pid,pgid,args -g "$p" 2>/dev/null || ps -o pid,pgid,args -p "$p" 2>/dev/null || true
      done
    else
      echo "pipeline: stopped"
    fi
    if audio_up; then
      show_devices
    else
      echo "audio server: not running"
    fi
    ;;
  offline)
    cmd_offline "$@"
    ;;
  selftest)
    cmd_selftest
    ;;
  *)
    die "unknown command: $CMD (try --help)"
    ;;
esac

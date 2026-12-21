# Voice Changer (Linux, PipeWire/PulseAudio + SoX)

A local, real-time voice changer for privacy, content creation, gaming,
accessibility and character voices. It changes pitch and timbre with SoX,
routes the result through a virtual microphone, and lets any call/chat app use
that virtual microphone as its input.

All audio is processed locally. Nothing is uploaded anywhere.

> **Please use it responsibly.** This is a pitch/timbre voice changer. It does
> **not** clone or imitate a specific real person's voice. Do not use it to
> impersonate real people or companies, defraud anyone, bypass voice
> verification, or break consent/recording laws.

## Features

- Real-time presets: `deep`, `bright`, `female`, `female-soft`, `anonymous`,
  `hacker`, `hacker-max`, `hacker-glitch`, `hacker-cipher`, `radio`, `robot`
- Works with any app that lets you select a microphone (Firefox/Chromium,
  Discord, Zoom, Teams, etc.)
- External microphone selection: USB, Bluetooth headsets, 3.5 mm headsets
- Automatically prefers an external USB/Bluetooth microphone over the laptop's
  built-in mic when one is connected
- Offline file processing (no live mic needed)
- Private test server + end-to-end self test
- Pure shell + SoX, easy to read and customize

## How it works

```
real mic ──▶ parec ──▶ sox effects ──▶ pacat ──▶ VoiceBus (null sink)
                                                   │
                                                   ▼ monitor
                                          VirtualMic (remap source)
                                                   │
                                          selected as mic in apps
```

1. `parec` captures raw mono 48 kHz PCM from the chosen microphone source.
2. `sox` applies the selected preset chain live: gain headroom, pitch shift,
   bass/treble EQ, high-pass/low-pass, overdrive, tremolo, chorus, reverb.
3. `pacat` plays the processed audio into the `VoiceBus` null sink. This is a
   virtual speaker whose output does not go to your real speakers.
4. `module-remap-source` exposes the monitor of `VoiceBus` as a normal
   microphone named `VirtualMic`.
5. In the call app you choose **VirtualMic** as the microphone. Its speaker
   output stays on your real headphones/speakers.

The presets only change pitch and timbre. They do not use a model of any
person's voice, and they do not clone speech.

The scripts use `pactl`, `parec` and `pacat` from PulseAudio's client tools.
Those work with both PulseAudio and PipeWire's PulseAudio compatibility layer.

### Modes

- **System mode (default):** uses your running desktop PipeWire/PulseAudio
  server. `start` creates `VoiceBus`/`VirtualMic` and launches the pipeline;
  `stop` removes them. It never starts or stops the desktop audio server.
- **`--isolated`:** starts a private PipeWire + WirePlumber + pipewire-pulse
  server under `.r/i/`. Only programs sharing that
  `XDG_RUNTIME_DIR` can see its devices. Useful in containers and headless
  machines.
- **`selftest`:** starts a throwaway private server under `.r/l/`, creates a
  synthetic input, runs the real `parec -> sox -> pacat` pipeline, records
  `VirtualMic`, checks that the spectral centroid moved, then cleans up. It
  does not touch your real microphone or desktop audio devices.

## Requirements

Core (system mode):

- Linux
- A running PipeWire or PulseAudio server
- `bash`
- `sox`
- `pactl`, `parec`, `pacat` (Debian package: `pulseaudio-utils`; Arch: `libpulse`)
- PipeWire or PulseAudio with `module-null-sink` and `module-remap-source`

For `selftest` / `--isolated`:

- `python3` with `numpy`
- `pipewire`, `wireplumber`, `pipewire-pulse` binaries
- optional `espeak-ng` (only needed if `samples/original.wav` is removed)
- optional `dbus-launch` (`dbus-x11` on Debian) for a private session bus

For wired headset port selection: `pavucontrol` (optional).
For Bluetooth headsets: Blueman or your desktop's Bluetooth settings.

**Not supported directly:** Windows and macOS. The scripts are Linux-specific.
On Windows, similar routing can be built with Voicemeeter/VB-Cable plus a voice
changer such as Voicemod; on macOS, BlackHole/Loopback plus a voice-processing
app. This repository does not include those versions.

## Install

On Debian/Ubuntu/Kali:

```bash
git clone https://github.com/<your-username>/voice-changer.git
cd voice-changer
./setup.sh
```

`setup.sh` detects `apt-get`, `dnf` or `pacman` and installs the core tools.
It does not install or switch your audio server. To install the core tools
manually:

```bash
# Debian / Ubuntu / Kali
sudo apt update
sudo apt install sox pulseaudio-utils python3-numpy espeak-ng

# selftest / isolated mode also needs PipeWire
sudo apt install pipewire wireplumber pipewire-pulse dbus-x11

# Fedora
sudo dnf install sox pulseaudio-utils python3-numpy espeak-ng
# selftest/isolated: sudo dnf install pipewire wireplumber pipewire-pulseaudio

# Arch
sudo pacman -S sox libpulse python-numpy espeak-ng
# selftest/isolated: sudo pacman -S pipewire wireplumber pipewire-pulse
```

Make sure your audio server is running and reachable:

```bash
pactl info
```

If you use PipeWire, you need PipeWire, WirePlumber and pipewire-pulse running
(for example, started by your desktop session). If you use PulseAudio, the
PulseAudio daemon must be running.

## Quick start

```bash
cd voice-changer
./voice-changer.sh mics          # show physical microphones
./voice-changer.sh start female  # auto-picks an external mic if connected
```

Then in your call app:

- **Microphone:** `VirtualMic`
- **Speaker:** your real headphones/speakers — **not** `VoiceBus`

Wear headphones to avoid an echo/feedback loop. If `VirtualMic` is not in the
app's list, start the pipeline first, then reload the call page or restart the
app. On a browser, check that the site is allowed to use the microphone.

```bash
./voice-changer.sh status
./voice-changer.sh stop
```

When `--input` is omitted, any USB/Bluetooth/headset microphone is preferred
over the laptop's built-in mic; otherwise the current default source is used.
You can also be explicit:

```bash
./voice-changer.sh start female --input "bluez_input.BA:9E:66:8B:87:58"
./voice-changer.sh start female --input external   # first non-built-in source
```

The script refuses to use `VirtualMic`/`VoiceBus.monitor` as the input, which
prevents a feedback loop.

## Using it on calls

### Browser calls (Google Meet, Teams web, Zoom web, etc.)

- Before joining, open the microphone dropdown and select **VirtualMic**.
- If already in a call: settings gear → Audio → Microphone → **VirtualMic**.
- If it is not listed: start the voice changer, then reload the page or
  restart the browser. Make sure microphone permission is set to Allow for the
  site. Chromium: `chrome://settings/content/microphone`; Firefox:
  `about:preferences#privacy` → Microphone → Settings.

### Apps without a microphone selector

Set `VirtualMic` as the system default source, **after** the pipeline is
already running:

```bash
pactl set-default-source VirtualMic
```

Restore your real microphone afterward:

```bash
pactl set-default-source <your-real-source-name>
./voice-changer.sh stop
```

### Tips

- Use headphones rather than open speakers.
- App-side noise suppression (for example Discord's Krisp) can reduce the
  character of `robot`/`radio` effects; lower or disable it if the effect gets
  choppy.
- For dropouts, increase latency: `./voice-changer.sh start deep --latency 80`.
- The preset starts with `gain -7` for headroom. If the processed voice is too
  quiet, raise the mic level in `pavucontrol` or the call app.

## Presets

| Preset | Effect |
| --- | --- |
| `deep` | lower pitch + warm low end |
| `bright` | higher pitch + crisp top end |
| `female` | higher pitch + brighter, thinner voice |
| `female-soft` | gentler higher-pitch version |
| `anonymous` | lower, darker, band-limited voice |
| `hacker` | deep, gritty, slightly robotic masked voice |
| `hacker-max` | deeper and heavier version of `hacker` |
| `hacker-glitch` | `hacker` plus flanger/phaser/echo glitches |
| `hacker-cipher` | heavier glitch + tremolo scrambler effect |
| `radio` | narrow telephone/radio band |
| `robot` | pitch drop + overdrive + tremolo + chorus + reverb |

Edit `presets.conf` to add your own. Each line is
`<name><TAB><sox effect chain>`. See `sox --help-effect <effect>` for options.
These are DSP effects, not voice cloning.

Preview files are in `samples/`: `original.wav`, `deep.wav`, `bright.wav`,
`female.wav`, `female-soft.wav`, `anonymous.wav`, `hacker.wav`,
`hacker-max.wav`, `hacker-glitch.wav`, `hacker-cipher.wav`, `radio.wav`,
`robot.wav`.

`hacker-cipher` is a **sound effect** that makes speech sound scrambled. It is
not cryptographic encryption, and it cannot add end-to-end encryption to an
arbitrary call app. Use an app with built-in end-to-end encryption for secure
calls.
They are generated from a synthetic eSpeak voice for comparison.

## External / headset microphones

1. Connect the earpods/headset/USB mic first.
2. List the physical inputs:

   ```bash
   ./voice-changer.sh mics
   ```

   Each line shows the source name, description, badge and active port:

   - `[external/USB/Bluetooth]` — a separate external device. Pass its name
     with `--input`.
   - `[headset on built-in card]` — a 3.5 mm headset on the laptop combo jack.
     The source name is still the built-in card, but the active port is the
     headset microphone. If it does not switch automatically, open
     `pavucontrol` → **Input Devices** and choose the headset mic port.
   - `[laptop/internal]` — the laptop's internal microphone.

3. Start with an explicit external mic:

   ```bash
   ./voice-changer.sh stop
   ./voice-changer.sh start female --input "<exact-source-name>"
   ```

   With only one external USB/Bluetooth mic connected you can use
   `--input external`. If several are connected, use the exact name.

- **Bluetooth earpods:** pair/connect them in Blueman or XFCE Bluetooth. The
  microphone only exists in hands-free (HFP/HSP) profile; A2DP is output-only.
  PipeWire normally switches profile when the mic is opened. While a headset
  mic is active, call output also goes through the headset profile, which is
  usually lower quality than A2DP. That is normal.
- **3.5 mm earpods:** the mic works only if the laptop jack is a combo headset
  jack (TRRS with mic). Otherwise use USB/Bluetooth or a separate mic.
- **Built-in mic:** use `--input` with the built-in source name if you
  explicitly want it when an external mic is connected.

## Offline processing

```bash
./voice-changer.sh offline deep input.wav output.wav
```

No audio server is involved; SoX processes the file directly.

## Self test

```bash
./voice-changer.sh selftest
```

Expected successful output is similar to:

```text
original: 3.73s  spectral centroid   542.6 Hz
captured: 4.10s  spectral centroid   387.3 Hz
SELFTEST PASS
```

This test requires the PipeWire binaries listed above and `python3` with
`numpy`. It writes `samples/selftest-capture.wav` and uses `.r/l/` for its
temporary server. It does not record from your real microphone.

## Troubleshooting

- **`pactl info` fails / no audio server:** start PipeWire + WirePlumber +
  pipewire-pulse (or PulseAudio), then retry. Then log out/in if you just
  installed the audio server.
- **`VirtualMic` not visible in the call app:** make sure `status` says
  `pipeline: running`; restart the app/browser after starting the pipeline;
  check the site’s microphone permission.
- **Choppy audio:** try `--latency 80` or `--latency 120`; prefer a wired
  headset for lower latency.
- **Bluetooth headset mic disappears:** reconnect the earpods; some headsets
  drop HFP when idle. Re-run `mics`.
- **Stale virtual devices after a crash:** `./voice-changer.sh stop` scans for
  and removes `VoiceBus`/`VirtualMic` even if the state files are missing.
  Manual check: `pactl list short modules | grep -E 'VoiceBus|VirtualMic'`.
- **Pipeline exits immediately:** check `.state/system/pipeline.log` (or the
  matching mode's log). Confirm `mics` shows the chosen input source.
- **Two pipelines / "already running":** run `./voice-changer.sh stop` first.
- **Bluetooth call audio is low quality:** expected when the headset mic is
  active (HFP). Use a wired mic if you want high-quality headset audio.

## Files

```text
voice-changer.sh   controller: start/stop/status/mics/offline/selftest
pipeline.sh        live audio worker: parec -> sox -> pacat
presets.conf       SoX effect chains (edit to add voices)
setup.sh           installs core dependencies via apt/dnf/pacman
samples/           synthetic preview WAVs
README.md          this file
LICENSE            MIT
```

The optional `.tools/` directory is not included. If present, the scripts use
it before system tools (handy for a Debian/Kali user-space install with no
root). A normal system-package install does not need it.

## Publishing to GitHub

This directory is ready to be pushed:

```bash
git remote add origin https://github.com/<your-username>/voice-changer.git
git push -u origin main
```

If you created the GitHub repository with a README already, pull first or use
`git push --force-with-lease` only if you are sure the remote is empty.
To share with friends without GitHub, compress the directory:

```bash
tar -czf voice-changer.tar.gz voice-changer/
```

## License

MIT. See `LICENSE`.

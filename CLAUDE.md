# CLAUDE.md

Context for Claude Code working in this repo. Read this first; the README has the user-facing details.

## Pull requests

These are the same in every one of Adam's repos; change them in all of them or none.

- Work goes on a `claude/<short-topic>` branch made from `main`, in small commits with plain messages. Never push to `main`, force-push, delete a branch or merge; Adam reviews and merges.
- Every pull request aims at `main`, never at another branch (a PR merged into a branch that is already in `main` never reaches `main`). If it needs another PR merged first, say which.
- Open a PR as a draft, and mark it ready only once it is done and tested (on the real device where it can be). Adam merges only ready PRs. The description says what changed and why, how to test it, and anything risky (wiring, mains power, flashing a device, Home Assistant changes).
- Before changing a ready PR, put it back to draft (`gh pr ready --undo`) and say why in a PR comment; mark it ready again when done. Before pushing to a PR's branch, check it is still open (`gh pr view <n> --json state`); once it is merged, changes go in a new PR from `main`. Never edit a merged PR's description to cover unmerged work.
- Every pull request includes a changelog entry in this repo's `CHANGELOG.md`: newest first, in plain language, saying what changed and what to do after merging. If there is none yet, the PR starts one.
- Home Assistant and ESPHome changes are delivered as files in the PR for Adam to apply. Never write to Home Assistant directly (reading its state is fine); the HA connectors are read-only on purpose, so don't look for a way around that. Give any HA-side setup as steps for Adam. Install anything on Home Assistant only through the Apps store or HACS, with Adam's approval, never through the Supervisor API.

## What this project is

Home Assistant integration for a **JVC KD-SX38MBT** car receiver, over its Bluetooth:

1. **The JVC Remote protocol** (Bluetooth Classic SPP, RFCOMM channel 16), decoded from the app's
   logcat: `PROTOCOL.md`. `tools/jvc-probe.py talk` speaks it; `tools/decode-logcat.py` decodes captures.
2. **The `jvc2mqtt` bridge**: radio control and status as HA entities over MQTT Discovery, in two
   versions that must stay drop-ins for each other: Python (`bridge/`, installed by `install.sh` as
   `jvc2mqtt.service`, `ENABLE_BRIDGE`) and Go (`cmd/jvc2mqtt` + `internal/`, for an Echo with TECHO5).
   MQTT password in `mqtt-password` beside the config (mode 600). Holds the radio's only remote slot;
   `switch.<prefix>_remote_link` off releases it for the phone app.

**Radio audio is not in this repo any more** (removed 2026-12-19; don't add Squeezelite/BlueALSA back).
The radio's music, and its track display and buttons (AVRCP), come from
**HomeAssDonkey/techo5-jvc-player** on an Echo, which also starts the Go bridge while the radio is
connected (`SPEAKER_WITH`). `install.sh` removes the old radio audio part (Squeezelite defaults,
`jvc2mqtt-radio-*` units, BlueALSA, the old HA token) from a host that still has it.

`install.sh` installs on a Debian/DietPi host: config `/etc/jvc2mqtt/jvc2mqtt.conf`, code in
`/opt/jvc2mqtt`, service `jvc2mqtt`, commands `jvc-probe`, `jvc-tests`, `jvc2mqtt-install`, `jvc2mqtt-check`.

The owner is Adam (GitHub `A7QG59F2`). He runs things from a **Windows PC**, so PowerShell for anything
on the PC side.

## Where it runs

| Part | Notes |
|---|---|
| JVC KD-SX38MBT | BT MAC `88:E0:34:B7:98:6C`. Accepts one remote at a time (the phone's Bluetooth must be off). |
| **GarageEcho** (now) | Echo Show 8 1st gen with TECHO5 (Alpine, aarch64 kernel, 32-bit ARM userland: use `jvc2mqtt-arm`), **192.168.1.131**, `ssh root@…`. techo5-jvc-player in `/data/speaker-player` (MA player `GarageRadio`, speaker file `speakers/kd-sx38mbt.conf`); the Go bridge in `/data/speaker-player/jvc2mqtt/` (config, `mqtt-password`, `state.json`), started by that speaker file's `SPEAKER_WITH`. Log: `/run/speaker-player/speaker.log`. Its adapter is `hci0`. Started at boot by `/data/techo5-linux/rc.local` (installed 2026-12-19; before that a TECHO5 update's reboot left the radio and the bridge off). |
| Odroid C2 (before) | 192.168.1.127 (Wi-Fi). Still has jvc2mqtt installed with the bridge off; its UB500 is unplugged and Squeezelite/BlueALSA are gone. Board setup is **HomeAssDonkey/ODroid-C2**. |
| Home Assistant | 192.168.1.3:8123, Mosquitto app (MQTT user `mosquitto`). Entities: `number.jvc_radio_*`, `select.jvc_radio_*`, `binary_sensor.jvc_radio_connected`, … (device "Car Radio"). |
| Adam's phone | Samsung SM-S938U1; adb needs **Auto Blocker off** |

A Linux host still works for the Python bridge (any box with Bluetooth in range; nothing may assume an
Odroid; the adapter is `BT_ADAPTER`).

## Key decisions (don't undo without asking)

- **The radio's audio and its controls are always on the same device** (now the GarageEcho). Only one
  host runs a bridge at a time: the radio takes one remote.
- **No BLE proxy on the same dongle** (on a Linux host). bt-proxy's constant BLE scanning makes outgoing
  BR/EDR connects from the RTL8761BU fail with "Host is down". `--check` warns when `bt-proxy` is active.
- **SPP and A2DP share one link** to the radio; the bridge must coexist with the radio audio.
- **Sound adjustments for radio playback are made on the radio** (bridge entities), never in Music
  Assistant's DSP: MA restarts playback on every DSP change.
- **The bridge's host owns the radio's clock**: set it (`3b 35` / `3b 37`) from local time on every connect
  and hourly. The host's time zone must be right.
- The MQTT password lives only in its own mode-600 file, never in the config or on a command line.

## Status (as of 2026-12-19)

- **Go bridge runs on the real radio** from the GarageEcho since 2026-12-18 (CI build from `main`): connects
  to MQTT and the radio, entities live in HA (volume, fader, balance, 13 EQ bands, presets, loudness, bass).
- The radio shows **STOP** whatever plays: the Echo's speaker player had no AVRCP player. techo5-jvc-player
  PR #3 adds one (fed by Music Assistant over Sendspin; it was `radio/avrcp-player.py` here, which followed HA;
  removed). Not yet tried on the radio.
- techo5-jvc-player PR #2 adds `speaker.sh calibrate`, which measures the radio's delay with the Echo's mics
  for grouping with Echos. Not yet tried on the radio either.
- `tools/jvc-tests.sh` (`jvc-tests`) runs the open protocol tests (needs a Linux host with Bluetooth).

## Next work

1. **Frame builder + live tests** (open points in PROTOCOL.md): subwoofer level scale (`3d 43` / `3d 44`),
   other `3d 14` parameters for the second color zone / night colors, key codes `09`+ (power?),
   Up/Down and play/pause on BT audio. With adb you can screenshot the phone (`adb shell screencap`) and
   tap the app (`adb shell input tap/swipe`), but ask first and put back any radio setting you change.
2. Confirm fader/balance ranges and the EQ band layout live.

## The Go version of the bridge

`cmd/jvc2mqtt` + `internal/` is the bridge in Go, so it can run without Python (on an Echo with TECHO5,
started by techo5-jvc-player's `SPEAKER_WITH`). It must stay a drop-in for `bridge/jvc2mqtt.py`: same
settings, topics, entities and radio commands. A change to one bridge goes into both, and
`test/compare.sh` must keep saying SAME. Dependencies are in `vendor/` (after changing one:
`go mod tidy && go mod vendor`). CI ("Go bridge") builds `jvc2mqtt-arm` and `jvc2mqtt-arm64` as artifacts.

## Conventions

- Shell scripts must pass `shellcheck -S warning` and `bash -n`. Keep `install.sh` idempotent and re-runnable.
- New settings go in `config/jvc2mqtt.conf.example` **and** the README settings table, with safe defaults
  in the scripts (`${VAR:-default}`). install.sh appends any example key missing from the live config.
  If a new setting is a per-install choice, also ask it in `configure()`.
- Switching a part off must undo what it set up; `--check` only reports enabled parts.
- Don't commit logcat captures (they contain whatever the phone was playing).

## Permissions

- This repo is public, so it doesn't ship a Claude Code `.claude/settings.json`. When a task needs `git push` or a pull request and pushing isn't already allowed in the session, ask the user at the start of that session whether to add the git-push rule: allow branch pushes, creating branches and pull requests; block force-pushes, pushes to `main` or `master`, deletes and merges. Don't push until they say yes.

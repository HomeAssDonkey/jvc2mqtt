# jvc2mqtt – JVC KD-SX38MBT car receiver ↔ Home Assistant

Control a **JVC KD-SX38MBT** car receiver from Home Assistant over the receiver's Bluetooth. The
bridge runs on **any Linux box with Bluetooth in range of the radio** (Debian, DietPi, Raspberry Pi OS;
the adapter is a setting, `BT_ADAPTER`), or, as the Go version, on an **Echo with TECHO5**, which is
where it runs now: the garage Echo plays Music Assistant to the radio
([techo5-jvc-player](https://github.com/HomeAssDonkey/techo5-jvc-player)) and runs the bridge beside it.

The radio accepts **one remote at a time**: while the bridge holds the link, the JVC Remote phone
app can't connect (turn `switch.car_radio_remote_link` off to let it in).

| Part | Status |
|---|---|
| **Protocol** of the JVC Remote app (Bluetooth Classic SPP) | Decoded: [`PROTOCOL.md`](PROTOCOL.md) |
| **`jvc-probe`**: pair, scan, listen, and talk to the radio | Works (`talk` answers the hello, ACKs, sets the clock, sends commands) |
| **Radio audio** and the radio's track display | Played by an Echo with [techo5-jvc-player](https://github.com/HomeAssDonkey/techo5-jvc-player), not by this repo (see [Radio audio](#radio-audio-music-assistant-through-the-radio)) |
| **`jvc2mqtt` bridge**: radio as HA entities over MQTT | Tested against a simulated radio |
| **Go version of the bridge**: one program, also runs on an Echo with TECHO5 | Same as the Python bridge on the simulated radio; **runs on the real radio** from the garage Echo since 2026-12-18 |

## The Go version of the bridge

`cmd/jvc2mqtt` is the bridge as one program with nothing to install beside it, so it can run where Python
can't, such as an Echo running [TECHO5](https://github.com/HuskerMinion/techo5). It reads the same settings
file and makes the same entities, so Home Assistant can't tell which one is running. Run only one at a
time: the radio takes one remote.

The Python bridge is the one `install.sh` sets up on a Linux host. On an Echo,
[techo5-jvc-player](https://github.com/HomeAssDonkey/techo5-jvc-player) plays to the radio (and shows the
track on its display), and starts this bridge whenever the radio connects. That is how the garage radio runs.

**Get it:** GitHub → **Actions** → newest **Go bridge** → **Artifacts** → `jvc2mqtt`. `jvc2mqtt-arm` is for
an Echo, `jvc2mqtt-arm64` for an Odroid C2. Or build it: `./build.sh`.

**On an Echo, beside the speaker player** (from PowerShell, then on the Echo):

```powershell
ssh root@ECHO-IP "mkdir -p /data/speaker-player/jvc2mqtt"
scp -O jvc2mqtt-arm root@ECHO-IP:/data/speaker-player/jvc2mqtt/jvc2mqtt
scp -O config/jvc2mqtt.conf.example root@ECHO-IP:/data/speaker-player/jvc2mqtt/jvc2mqtt.conf
```

```sh
cd /data/speaker-player/jvc2mqtt
chmod 755 jvc2mqtt
vi jvc2mqtt.conf                 # JVC_MAC, BT_ADAPTER="hci0", MQTT_HOST (HA's address), MQTT_USER
cat > mqtt-password              # the MQTT password, then Ctrl-D
chmod 600 mqtt-password jvc2mqtt.conf
```

Then in the radio's file under `/data/speaker-player/speakers/`:

```sh
SPEAKER_WITH="JVC2MQTT_CONF=/data/speaker-player/jvc2mqtt/jvc2mqtt.conf JVC2MQTT_STATE=/data/speaker-player/jvc2mqtt/state.json /data/speaker-player/jvc2mqtt/jvc2mqtt"
```

and `/data/speaker-player/speaker.sh restart`. If another host ran the bridge before, turn it off there first
(`ENABLE_BRIDGE="0"`, then `jvc2mqtt-install`): the radio takes one remote. The speaker player's log
(`/data/speaker-player/speaker.sh log`) then shows `MQTT connected` and `radio connected`.

| Setting | Default | |
|---|---|---|
| `JVC2MQTT_CONF` | `/etc/jvc2mqtt/jvc2mqtt.conf` | the settings file |
| `JVC2MQTT_MQTT_PASSWORD` | `mqtt-password` beside it | the MQTT password file |
| `JVC2MQTT_STATE` | `/var/lib/jvc2mqtt/state.json` | remembers the Remote link and Keep on BT audio switches |

**Tests:** `go test ./...`, and `test/compare.sh` runs both bridges against a simulated radio
(`test/fake_radio.py`) and a local Mosquitto and checks they send exactly the same.

## Install

On the computer that will talk to the radio (Debian/DietPi/Raspberry Pi OS with a Bluetooth adapter):

```bash
apt-get update && apt-get install -y git
git clone https://github.com/HomeAssDonkey/jvc2mqtt /opt/jvc2mqtt/src
cd /opt/jvc2mqtt/src && ./install.sh
```

Over SSH use `ssh -t` so it can ask its questions:

```
Radio's Bluetooth address (bluetoothctl devices) [88:E0:34:B7:98:6C]
Run the jvc2mqtt bridge (radio settings as Home Assistant entities over MQTT)? [y/N]
  Home Assistant address, e.g. http://192.168.1.3:8123 ... []
  MQTT broker (empty = Home Assistant's host) []
  MQTT user / password
```

On an Odroid, turn on **Bluetooth** (the UB500) in `odroid-ha-install --configure` first, and leave the
**Bluetooth proxy off**: its constant BLE scanning stops the dongle from opening a connection to the
radio ("Host is down"). A link that's already open survives scanning.

Afterwards:

```bash
jvc2mqtt-check                    # health report
jvc2mqtt-install --configure      # change the answers
jvc2mqtt-install                  # pull the latest version and re-apply
```

**The radio's clock** is set from this computer's local time on every connect (and hourly by the
bridge), so the time zone must be right (`timedatectl`; on the Odroid, `TIMEZONE` in its config).

## 1. Pair the computer with the radio

Turn the **phone's Bluetooth off** first, because the receiver only accepts one remote at a time.

```bash
sudo bluetoothctl
  power on
  agent on
  default-agent
  scan on            # wait for KD-SX38MBT  88:E0:34:B7:98:6C
  scan off
  pair 88:E0:34:B7:98:6C
  trust 88:E0:34:B7:98:6C
  quit
```

On the receiver: **[REMOTE APP] → [SELECT] → [ANDROID] → [ANDROID LIST]** and pick this computer (its hostname).

## 2. Find the SPP channel

```bash
sudo jvc-probe scan
```

Open RFCOMM channels are **7, 9 and 16**. **Channel 16 is the JVC Remote link** (`JVC_CHANNEL`).
7 and 9 are most likely hands-free (HFP) and another profile.

## 3. Talk to the radio

Every frame needs a fresh sequence number and CRC, and the radio's `3b 02` hello must be answered
within ~20 s or it drops the link (see [`PROTOCOL.md`](PROTOCOL.md) → Connect handshake). `talk`
does all of that (hello, ACKs, the app's startup queries, clock/date from local time):

```bash
sudo jvc-probe talk --do "11 05 08" --do "sleep 2" --do "11 05 07"   # Vol+, Vol−
sudo jvc-probe listen --channel 16                                     # just print what it sends
```

## 4. Capture more of the app's commands (phone + PC)

JVC Remote logs every frame it sends and receives to logcat, so no HCI snoop log or Wireshark
is needed. On the PC, with the phone on USB debugging (on Samsung, **Auto Blocker must be off**
or adb is blocked):

```powershell
adb logcat -c; adb logcat -v time > jvc-logcat.txt
```

Press buttons in JVC Remote **one at a time**, noting the order, then stop with Ctrl+C and decode:

```powershell
python tools\decode-logcat.py jvc-logcat.txt              # frames + touch events
python tools\decode-logcat.py jvc-logcat.txt --after 00:20:00 --all
```

The log contains whatever the phone is playing (track names etc.), so don't commit it.

Fallback if a future app version stops logging: **Developer options → Enable Bluetooth HCI snoop
log**, Bluetooth off/on, capture, then `adb bugreport` and open `btsnoop_hci.log` in Wireshark
(`btrfcomm || btspp`).

## Radio audio (Music Assistant through the radio)

The radio's music isn't played from this repo any more. An **Echo running TECHO5** plays it with
[techo5-jvc-player](https://github.com/HomeAssDonkey/techo5-jvc-player), a Music Assistant (Sendspin)
player for one Bluetooth speaker, and runs the Go bridge beside it ([above](#the-go-version-of-the-bridge)), so
the radio's audio and its controls are always on the same device. That player also shows the track on the
radio's display and takes its buttons.

(Until 2026-12 this repo played to the radio itself, with Squeezelite → BlueALSA → A2DP and an AVRCP player
that followed Home Assistant. `install.sh` removes those from a host that still has them.)

**The player's volume = the radio's volume.** Music Assistant can set the radio's own volume instead of
turning down the audio it sends. It sends 0 … 100, so use the percent entity, not
`number.car_radio_volume` (0 … 50, where 40 % would come out as 80 %). In Music Assistant:

1. *Settings → Providers → Home Assistant → Player Volume Control entities*: add
   `number.<prefix>_volume_percent`.
2. *Settings → Players →* the radio's player *→ Volume control*: pick that entity.

Every app that sets the player's volume then turns the radio itself. Turn the radio down first: 100 % is
the radio's loudest (50, or 30 on Low Power).

**Sound settings for radio playback are made on the radio** (the bridge's EQ, loudness, bass,
fader/balance entities), not with Music Assistant's DSP: MA restarts playback on every DSP change.

## Settings (`/etc/jvc2mqtt/jvc2mqtt.conf`)

| Key | Default | Meaning |
|---|---|---|
| `JVC_MAC` | empty | The radio's Bluetooth address (asked by `--configure`) |
| `JVC_CHANNEL` | `16` | RFCOMM channel of the JVC Remote (SPP) service |
| `BT_ADAPTER` | `hci0` | Bluetooth adapter that talks to the radio: its name or its address (`bluetoothctl list`). Use the address if there is more than one adapter, since the numbers can change |
| `HA_API_URL` | empty | Home Assistant's address, e.g. `http://192.168.1.3:8123`; its host is the MQTT broker when `MQTT_HOST` is empty |
| `ENABLE_BRIDGE` | `0` | The jvc2mqtt bridge (asked by `--configure`) |
| `MQTT_HOST` / `MQTT_PORT` | empty (the host in `HA_API_URL`, else `homeassistant.local`) / `1883` | MQTT broker (the Mosquitto app) |
| `MQTT_USER` | empty | MQTT user; the password is kept in `/etc/jvc2mqtt/mqtt-password` (mode 600), never in the config |
| `RADIO_ENTITY_PREFIX` | `car_radio` | Entity IDs are `<domain>.<prefix>_<setting>` |
| `MQTT_PREFIX` / `HA_DISCOVERY_PREFIX` | `jvc2mqtt` / `homeassistant` | Topic prefixes |

## Bridge (`jvc2mqtt.service`, `ENABLE_BRIDGE`)

Keeps the RFCOMM link open (hello, ACKs, reconnect when it drops), sets the radio's clock on connect
and hourly, and creates these entities through MQTT Discovery (device **Car Radio**):

| Entity | Radio side |
|---|---|
| `number.car_radio_volume` | 0 … 50, reported by `12 04`; set by stepping Vol+/Vol−. Shows the new value at once and the radio's real one when the steps finish; a newer value steers a run already going. The top is the radio's own AMP GAIN setting (Low Power stops at 30) |
| `number.car_radio_volume_percent` | The same volume as 0 … 100 %, for Music Assistant (below) |
| `number.car_radio_fader`, `number.car_radio_balance` | −15 … +15, + = front / right; get `3d 0b`, set `3d 0c` |
| `select.car_radio_eq_preset` | 11 presets incl. USER; `3d 0e` / `3d 0f` |
| `number.car_radio_eq_band_01` … `_13` | dB (62.5 Hz … 16 kHz), `3d 04` / `3d 05`; edits within 1 s are saved together |
| `select.car_radio_loudness` | Off, Level 1–2; `3d 4c` / `3d 4d` |
| `select.car_radio_bass_boost` | Off, Level 1–5; `3d 49` / `3d 4a` |
| `switch.car_radio_bass_extend` | `3d 40` / `3d 41` |
| `select.car_radio_source` | AUX, AM, FM, BT audio; `11 01` |
| `sensor.car_radio_tuner`, `_rds`, `_title`, `_artist` | notifications |
| `switch.car_radio_remote_link` | off = let go of the radio so the JVC Remote app can connect |
| `switch.car_radio_keep_bt` | **Keep on BT audio**: on = whenever the radio is on AUX, AM or FM (picked on the radio or in Home Assistant), the bridge puts it back on BT audio about a second later; also on every connect. If the radio won't stay there it tries less often, down to once a minute. Off by default, remembered across restarts |
| `binary_sensor.car_radio_connected` | link up |

The ranges of fader/balance and the EQ bands' layout are still to be confirmed live
(`jvc-tests balance`). Stop the bridge before using `jvc-probe` or `jvc-tests`
(`systemctl stop jvc2mqtt`), since only one remote can talk to the radio.

The Music Assistant player for the radio is the Echo's (`GarageRadio`), not this repo's.

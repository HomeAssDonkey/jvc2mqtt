#!/bin/bash
# =============================================================================
#  jvc2mqtt  →  JVC KD-SX38MBT car receiver  ↔  Home Assistant
#  Target: any Debian / DietPi / Raspberry Pi OS box with BlueZ and a
#          Bluetooth adapter in range of the radio (BT_ADAPTER, default hci0).
#          The first host is an Odroid C2 with a TP-Link UB500, but nothing
#          here depends on it.
#
#  Usage (as root, from a clone of this repo):
#      sudo ./install.sh              # install / update
#      sudo ./install.sh --configure  # (re)answer the questions, then install
#      sudo ./install.sh --check      # just print a health report
#
#  Installs the JVC tools (jvc-probe, protocol in PROTOCOL.md) and, if switched
#  on, the jvc2mqtt bridge (the radio's settings as Home Assistant entities).
#  Safe to re-run. The radio's music isn't played from here any more: an Echo
#  with techo5-jvc-player plays it, and runs the Go bridge beside it (README).
#  Settings: /etc/jvc2mqtt/jvc2mqtt.conf
#
#  The Bluetooth adapter's firmware and power-up belong to the host's own
#  setup (on an Odroid: ENABLE_BLUETOOTH in ODroid-C2-bluetooth-proxy).
# =============================================================================
set -euo pipefail

REPO_URL="https://github.com/HomeAssDonkey/jvc2mqtt"
CONF_DIR=/etc/jvc2mqtt
CONF="$CONF_DIR/jvc2mqtt.conf"
# Left by older versions (the radio's track display, which now runs on the Echo)
OLD_HA_TOKEN_FILE="$CONF_DIR/ha-token"
MQTT_PASSWORD_FILE="$CONF_DIR/mqtt-password"
APP_DIR=/opt/jvc2mqtt
LOG=/var/log/jvc2mqtt-install.log
# Where the radio parts lived before they moved out of the Odroid repo (cleaned up once)
OLD_APP_DIR=/opt/odroid-ha

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

c_ok=$'\e[32m'; c_warn=$'\e[33m'; c_err=$'\e[31m'; c_off=$'\e[0m'
say()  { echo "${c_ok}==>${c_off} $*"; }
warn() { echo "${c_warn}[!]${c_off} $*"; }
die()  { echo "${c_err}[x]${c_off} $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Run as root:  sudo $0"

# ─── Settings ─────────────────────────────────────────────────────────────────
load_conf() {
    # shellcheck source=/dev/null
    if [ -r "$CONF" ]; then . "$CONF"; fi
    : "${JVC_MAC:=}" "${JVC_CHANNEL:=16}" "${BT_ADAPTER:=hci0}"
    : "${ENABLE_BRIDGE:=0}" "${MQTT_HOST:=}" "${MQTT_PORT:=1883}" "${MQTT_USER:=}"
    : "${RADIO_ENTITY_PREFIX:=jvc_radio}"
}
on() { [ "${!1:-0}" = "1" ]; }
# Prints "hciN ADDRESS" for BT_ADAPTER, which is a name (hci0) or the adapter's own address
# (stays the same when Linux renumbers adapters). Fails if that adapter isn't there.
find_adapter() {
    local want=${BT_ADAPTER:-hci0} sys name addr
    for sys in /sys/class/bluetooth/hci*; do
        name=${sys##*/}
        [[ $name =~ ^hci[0-9]+$ ]] || continue
        addr=$(busctl --system get-property org.bluez "/org/bluez/$name" \
            org.bluez.Adapter1 Address 2>/dev/null | cut -d'"' -f2)
        [ -n "$addr" ] || continue
        if [ "$name" = "$want" ] || [ "${addr^^}" = "${want^^}" ]; then
            echo "$name $addr"
            return 0
        fi
    done
    return 1
}
# The adapter's own address, so bluetoothctl looks at BT_ADAPTER and not just the default one
adapter_addr() { find_adapter | cut -d' ' -f2 || true; }
onoff() { on "$1" && echo on || echo off; }
# Same fallback as the bridge: MQTT_HOST, else the host in HA_API_URL, else homeassistant.local
mqtt_host() {
    local h=${MQTT_HOST:-}
    [ -n "$h" ] || h=$(printf '%s' "${HA_API_URL:-}" | sed -nE 's|^[a-z]+://\[?([^]/:]+).*|\1|p')
    echo "${h:-homeassistant.local}"
}

# ─── Health report ────────────────────────────────────────────────────────────
check() {
    echo "── jvc2mqtt ──"
    echo "  host:        $(hostname)  adapter $BT_ADAPTER $(adapter_addr)"
    echo "  radio:       ${JVC_MAC:-(JVC_MAC not set)}  channel ${JVC_CHANNEL}"
    echo "  bridge:      $(onoff ENABLE_BRIDGE)"
    echo "  time zone:   $(readlink -f /etc/localtime 2>/dev/null | sed 's|^.*/zoneinfo/||')  ($(date '+%H:%M'); the radio's clock follows it)"
    echo "── Bluetooth ──"
    if [ -n "$(adapter_addr)" ]; then
        # shellcheck disable=SC2046  # no address = default controller
        bluetoothctl show $(adapter_addr) 2>/dev/null | grep -E 'Controller|Powered|Discovering' | sed 's/^/  /'
    else
        echo "  ${c_warn}no Bluetooth adapter $BT_ADAPTER (set BT_ADAPTER, see hciconfig / ls /sys/class/bluetooth)${c_off}"
    fi
    if [ -n "$JVC_MAC" ]; then
        echo "  radio paired: $(bluetoothctl info "$JVC_MAC" 2>/dev/null | grep -q 'Paired: yes' && echo yes || echo 'no (see README: pair the radio)')"
    fi
    if systemctl is-active --quiet bt-proxy 2>/dev/null; then
        echo "  ${c_warn}bt-proxy is running: its BLE scanning blocks connecting to the radio${c_off}"
    fi
    echo "── Services ──"
    printf "  %-11s %s\n" bluetooth "$(systemctl is-active bluetooth 2>/dev/null || true)"
    printf "  %-11s %s\n" jvc-probe "$([ -x "$APP_DIR/tools/jvc-probe.py" ] && echo installed || echo missing)"
    if on ENABLE_BRIDGE; then
        printf "  %-11s %s\n" jvc2mqtt "$(systemctl is-active jvc2mqtt 2>/dev/null || true)"
        printf "  %-11s %s\n" MQTT "$(mqtt_host):$MQTT_PORT user ${MQTT_USER:-(none)}$([ -s "$MQTT_PASSWORD_FILE" ] || echo ', no password saved')"
        echo "  entities:   number.${RADIO_ENTITY_PREFIX}_{volume,fader,balance,eq_band_01…13}"
        echo "              select.${RADIO_ENTITY_PREFIX}_{eq_preset,loudness,bass_boost,source}"
        echo "              switch.${RADIO_ENTITY_PREFIX}_{bass_extend,remote_link}"
        journalctl -u jvc2mqtt -n 3 --no-pager -o cat 2>/dev/null | sed 's/^/  log: /' || true
    fi
}
if [ "${1:-}" = "--check" ]; then
    load_conf; check; exit 0
fi

# ─── If run standalone, fetch the repo ────────────────────────────────────────
if [ ! -f "$SRC_DIR/tools/jvc-probe.py" ]; then
    say "Repo files not next to the script, cloning $REPO_URL"
    command -v git >/dev/null || { apt-get update; apt-get install -y git; }
    rm -rf "$APP_DIR/src"
    git clone --depth 1 "$REPO_URL" "$APP_DIR/src"
    exec bash "$APP_DIR/src/install.sh" "$@"
fi

# ─── Config helpers ───────────────────────────────────────────────────────────
# KEY="value" into a config file, replacing the existing line or appending one.
set_conf_in() {
    local file=$1 key=$2 val=$3
    val=${val//\\/\\\\}; val=${val//\"/\\\"}; val=${val//\$/\\\$}; val=${val//\`/\\\`}
    if grep -q "^$key=" "$file"; then
        K="$key" V="$val" awk 'BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"] }
            index($0, k "=") == 1 { print k "=\"" v "\""; next } { print }' "$file" >"$file.tmp"
        cat "$file.tmp" >"$file"; rm -f "$file.tmp"
    else
        printf '%s="%s"\n' "$key" "$val" >>"$file"
    fi
}
set_conf() { set_conf_in "$CONF" "$1" "$2"; }
ask_yn() {   # $1: variable  $2: question   (Enter keeps the current value)
    local var=$1 cur=${!1:-0} ans hint
    [ "$cur" = 1 ] && hint="Y/n" || hint="y/N"
    while true; do
        read -rp "$2 [$hint] " ans
        case "${ans,,}" in
            "")     break ;;
            y|yes)  cur=1; break ;;
            n|no)   cur=0; break ;;
        esac
    done
    printf -v "$var" '%s' "$cur"; set_conf "$var" "$cur"
}
ask_str() {  # $1: variable  $2: question
    local var=$1 ans
    read -rp "$2 [${!1:-}] " ans
    [ -n "$ans" ] && printf -v "$var" '%s' "$ans"
    set_conf "$var" "${!var:-}"
}
# MQTT password for the bridge, kept only in its own root-only file.
read_mqtt_password() {
    local change=y pw
    if [ -s "$MQTT_PASSWORD_FILE" ]; then
        read -rp "  An MQTT password is already saved. Change it? [y/N] " change
    fi
    case "${change,,}" in y|yes) ;; *) return 0 ;; esac
    read -rsp "  MQTT password: " pw; echo
    [ -n "$pw" ] || return 0
    (umask 077; printf '%s\n' "$pw" >"$MQTT_PASSWORD_FILE")
    chmod 600 "$MQTT_PASSWORD_FILE"
}
configure() {
    [ -t 0 ] || die "--configure needs a terminal (use: ssh -t root@<host> jvc2mqtt-install --configure)"
    echo
    echo "JVC radio setup. Press Enter to keep the value in [brackets]."
    echo
    while true; do
        ask_str JVC_MAC "Radio's Bluetooth address (bluetoothctl devices)"
        [[ $JVC_MAC =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] && break
        warn "That isn't a Bluetooth address like 88:E0:34:B7:98:6C."
    done
    ask_yn ENABLE_BRIDGE "Run the jvc2mqtt bridge (radio settings as Home Assistant entities over MQTT)?"
    if on ENABLE_BRIDGE; then
        echo "  The bridge holds the radio's remote link, so the JVC Remote phone app can't connect"
        echo "  while it does. Turn switch.${RADIO_ENTITY_PREFIX}_remote_link off in HA to let the app in."
        ask_str HA_API_URL "  Home Assistant address, e.g. http://192.168.1.3:8123 (the broker's host if MQTT_HOST is empty)"
        ask_str MQTT_HOST "  MQTT broker (empty = Home Assistant's host)"
        ask_str MQTT_PORT "  MQTT port"
        ask_str MQTT_USER "  MQTT user (a Home Assistant user works with the Mosquitto app)"
        read_mqtt_password
    fi
    echo
    say "Saved to $CONF. Change it any time with:  jvc2mqtt-install --configure"
    echo
}

# ─── Config ───────────────────────────────────────────────────────────────────
mkdir -p "$CONF_DIR"
NEW_CONF=0
if [ ! -f "$CONF" ]; then
    cp "$SRC_DIR/config/jvc2mqtt.conf.example" "$CONF"
    NEW_CONF=1
fi
# Settings the repo no longer has: take them out so the config doesn't suggest they still work
# 2026-11 VOLUME_LIMIT: the volume's top is the radio's AMP GAIN setting.
# 2026-12 the radio audio part (Squeezelite, BlueALSA, the track display): the Echo plays to the radio now.
RETIRED_KEYS="VOLUME_LIMIT ENABLE_RADIO_AUDIO RADIO_AUDIO_NAME RADIO_AUDIO_SERVER RADIO_RECONNECT_SECONDS
 SQUEEZELITE_BUFFER SQUEEZELITE_ALSA SQUEEZELITE_MAC RADIO_IDLE_STATUS RADIO_IDLE_TEXT RADIO_HA_ENTITY"
RETIRED_KEYS=$(echo $RETIRED_KEYS)   # one line, single spaces
if grep -qE "^(${RETIRED_KEYS// /|})=" "$CONF"; then
    sed -i -E "/^(${RETIRED_KEYS// /|})=/d; /^# Highest volume Home Assistant may set/d" "$CONF"
    say "Removed retired settings from $CONF: $RETIRED_KEYS"
fi
# Settings added to the repo after this was set up: append them with their defaults
ADDED=""
while IFS= read -r line; do
    key=${line%%=*}
    if ! grep -q "^$key=" "$CONF"; then
        [ -z "$ADDED" ] && printf '\n# Added by install.sh (new settings, defaults from the repo)\n' >>"$CONF"
        echo "$line" >>"$CONF"; ADDED="$ADDED $key"
    fi
done < <(grep -E '^[A-Z_][A-Z0-9_]*=' "$SRC_DIR/config/jvc2mqtt.conf.example")
load_conf
[ -n "$ADDED" ] && say "New settings added to $CONF:$ADDED"
if [ "${1:-}" = "--configure" ] || { [ "$NEW_CONF" = 1 ] && [ -t 0 ]; }; then
    configure
    load_conf
elif [ "$NEW_CONF" = 1 ]; then
    warn "Created $CONF with defaults. Run  jvc2mqtt-install --configure  to set the radio's address."
fi
if on ENABLE_BRIDGE && [ -z "$JVC_MAC" ]; then
    warn "ENABLE_BRIDGE is on but JVC_MAC is empty. Set it with  jvc2mqtt-install --configure"
fi

exec > >(tee -a "$LOG") 2>&1
say "Install started $(date)  (log: $LOG)"

export DEBIAN_FRONTEND=noninteractive
APT="apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

# ─── 1. Packages ──────────────────────────────────────────────────────────────
say "Installing packages"
apt-get update
$APT install bluez rfkill python3 git ca-certificates
on ENABLE_BRIDGE && $APT install python3-paho-mqtt

# ─── 2. Bluetooth on ──────────────────────────────────────────────────────────
rfkill unblock bluetooth 2>/dev/null || true
systemctl enable --now bluetooth
[ -n "$(adapter_addr)" ] || warn "No Bluetooth adapter $BT_ADAPTER found. Check the dongle and its firmware (on an Odroid: ENABLE_BLUETOOTH), or set BT_ADAPTER."
if systemctl is-active --quiet bt-proxy 2>/dev/null; then
    warn "bt-proxy is running: its BLE scanning stops the dongle from connecting to the radio. Turn the proxy off on this board."
fi

# ─── 3. JVC tools ─────────────────────────────────────────────────────────────
say "Installing the JVC tools"
install -d "$APP_DIR/tools"
install -m 755 "$SRC_DIR/tools/jvc-probe.py" "$APP_DIR/tools/jvc-probe.py"
install -m 755 "$SRC_DIR/tools/decode-logcat.py" "$APP_DIR/tools/decode-logcat.py"
install -m 755 "$SRC_DIR/tools/jvc-tests.sh" "$APP_DIR/tools/jvc-tests.sh"
install -m 644 "$SRC_DIR/PROTOCOL.md" "$APP_DIR/PROTOCOL.md"
ln -sf "$APP_DIR/tools/jvc-probe.py" /usr/local/sbin/jvc-probe
ln -sf "$APP_DIR/tools/jvc-tests.sh" /usr/local/sbin/jvc-tests

# ─── 4. The old radio audio part: take it off a host that still has it ──────
# Squeezelite → BlueALSA → the radio, and the AVRCP track display, used to run
# here. The radio's music now plays from an Echo (techo5-jvc-player), which also
# shows the track, so a host that had them gets them removed once.
SQ_DEFAULTS=/etc/default/squeezelite
for u in jvc2mqtt-radio-avrcp jvc2mqtt-radio-link odroid-ha-radio-avrcp odroid-ha-radio-link; do
    if [ -f "/etc/systemd/system/$u.service" ]; then
        say "Removing the old radio audio service $u"
        systemctl disable --now "$u" 2>/dev/null || true
        rm -f "/etc/systemd/system/$u.service"
        OLD_RADIO=1
    fi
done
if [ -f /etc/systemd/system/squeezelite.service.d/zz-stop-before-bluealsa.conf ] || [ "${OLD_RADIO:-0}" = 1 ]; then
    rm -f /etc/systemd/system/squeezelite.service.d/zz-stop-before-bluealsa.conf
    rmdir --ignore-fail-on-non-empty /etc/systemd/system/squeezelite.service.d 2>/dev/null || true
    systemctl daemon-reload
    if dpkg -s squeezelite >/dev/null 2>&1; then
        systemctl disable --now squeezelite 2>/dev/null || true
        [ -f "$SQ_DEFAULTS.dietpi-orig" ] && mv -f "$SQ_DEFAULTS.dietpi-orig" "$SQ_DEFAULTS"
        warn "Squeezelite is stopped and disabled. Remove it with  apt-get purge squeezelite  if nothing else uses it."
    fi
    systemctl disable --now bluealsa-aplay bluealsa 2>/dev/null || true
fi
rm -rf "$APP_DIR/radio" "$OLD_APP_DIR/jvc" "$OLD_APP_DIR/radio"
if [ -f "$OLD_HA_TOKEN_FILE" ]; then
    rm -f "$OLD_HA_TOKEN_FILE"
    warn "Deleted $OLD_HA_TOKEN_FILE (the Home Assistant token the track display used)."
    warn "Revoke it in Home Assistant: your profile → Security → Long-lived access tokens."
fi

# ─── 5. The jvc2mqtt bridge (radio settings ↔ Home Assistant over MQTT) ──────
BRIDGE_UNIT=/etc/systemd/system/jvc2mqtt.service
if on ENABLE_BRIDGE; then
    say "Setting up the jvc2mqtt bridge"
    install -d "$APP_DIR/bridge" /var/lib/jvc2mqtt
    install -m 644 "$SRC_DIR/bridge/jvcproto.py" "$APP_DIR/bridge/jvcproto.py"
    install -m 755 "$SRC_DIR/bridge/jvc2mqtt.py" "$APP_DIR/bridge/jvc2mqtt.py"
    if [ -s "$MQTT_PASSWORD_FILE" ]; then
        chmod 600 "$MQTT_PASSWORD_FILE"
    elif [ -n "$MQTT_USER" ]; then
        warn "MQTT_USER is set but there's no password in $MQTT_PASSWORD_FILE (jvc2mqtt-install --configure)"
    fi
    cat >"$BRIDGE_UNIT" <<EOF
# Generated by jvc2mqtt install.sh
[Unit]
Description=JVC radio <-> Home Assistant over MQTT (jvc2mqtt)
After=bluetooth.service network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 $APP_DIR/bridge/jvc2mqtt.py
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable jvc2mqtt
    systemctl restart jvc2mqtt
else
    if [ -f "$BRIDGE_UNIT" ]; then
        systemctl disable --now jvc2mqtt 2>/dev/null || true
        rm -f "$BRIDGE_UNIT"
        systemctl daemon-reload
    fi
    rm -rf "$APP_DIR/bridge"
fi

# ─── 6. Convenience commands ──────────────────────────────────────────────────
install -m 755 "$SRC_DIR/install.sh" /usr/local/sbin/jvc2mqtt-install
cat > /usr/local/bin/jvc2mqtt-check <<'EOF'
#!/bin/sh
exec sudo /usr/local/sbin/jvc2mqtt-install --check
EOF
chmod 755 /usr/local/bin/jvc2mqtt-check

say "Done."
check
echo
echo "Next steps"
if [ -n "$JVC_MAC" ] && ! bluetoothctl info "$JVC_MAC" 2>/dev/null | grep -q 'Paired: yes'; then
    echo "  - Pair the radio: README.md \"1. Pair the computer with the radio\"."
fi
cat <<EOF
  - Talk to the radio:      jvc-probe talk --do "11 05 08"   (Vol+; stop the bridge first)
  - Protocol tests:         jvc-tests balance|sub|colors|key NN|btkeys
  - Change settings:        jvc2mqtt-install --configure
  - Health report:          jvc2mqtt-check
  - Pull latest + re-apply: jvc2mqtt-install
EOF

# Changelog

Newest first.

## Unreleased

- **The radio is now called "JVC Radio" everywhere, not "Car Radio".** The default `RADIO_ENTITY_PREFIX` is `jvc_radio` (was `car_radio`), so new entities are named like `switch.jvc_radio_keep_bt`, and the device in Home Assistant is named **JVC Radio**. Changed in both bridges, `install.sh`, the example config, the README and the tests. Entities that already exist keep their IDs: their unique IDs come from the radio's Bluetooth address, not from the prefix.
  After merging: on the GarageEcho, set `RADIO_ENTITY_PREFIX="jvc_radio"` in `/data/speaker-player/jvc2mqtt/jvc2mqtt.conf` and put the new `jvc2mqtt-arm` there (GitHub → Actions → newest **Go bridge** → Artifacts), then stop the bridge (`kill $(pgrep -f jvc2mqtt/jvc2mqtt)`); the speaker player starts it again 10 s later. The MQTT topics move from `jvc2mqtt/car_radio/…` to `jvc2mqtt/jvc_radio/…`; Home Assistant follows by itself. On the Odroid nothing to do (its bridge is off).
- **Claude's rules now come from one place.** The pull request rules that were repeated in `CLAUDE.md` now live in `HomeAssDonkey/claude-repo-template` and are copied into this repo's `.claude/` folder automatically; `CLAUDE.md` just points to `.claude/shared-rules.md`. New with it: a push guard (`.claude/hooks/guard-push`) that stops Claude from pushing to `main`, force-pushing or deleting branches, and short rules on making new repos from the template and on line endings. Nothing in the project itself changed.
  After merging: nothing. Later rule changes arrive on `main` as commits named "Sync shared Claude rules"; they need no review here.
- **New switch, Keep on BT audio** (`switch.<prefix>_keep_bt`, so `switch.jvc_radio_keep_bt` in the garage). While it is on, the bridge puts the radio back on BT audio about a second after it goes to AUX, AM or FM, and selects BT audio once each time it connects. Off at first, and remembered across restarts. If the radio won't stay on BT audio, the bridge tries less and less often, down to once a minute. In both bridges; tested against the simulated radio, not the real one yet.
  After merging: put the new `jvc2mqtt-arm` (GitHub → Actions → newest **Go bridge** → Artifacts) on the GarageEcho, then turn on the switch on the Car Radio device in Home Assistant.
- The pull request rules in `CLAUDE.md` are now the same in all of Adam's repos: every PR aims at `main`, stays a draft until it is done and tested, and goes back to draft (with a comment saying why) before it is changed. So: merge only PRs that aren't drafts. Nothing in the project itself changed.
  After merging: nothing to do.
- CLAUDE.md: the GarageEcho now starts the speaker player and the bridge at boot (`rc.local`), and the radio's STOP display and timing are being fixed in techo5-jvc-player. Nothing to do.
- **Radio audio has moved to the garage Echo, so it's gone from here.** The Squeezelite → BlueALSA player, `radio-link.sh` and the AVRCP track display (`avrcp-player.py`) are removed, with their settings (`ENABLE_RADIO_AUDIO`, `RADIO_AUDIO_*`, `RADIO_RECONNECT_SECONDS`, `SQUEEZELITE_*`, `RADIO_IDLE_*`, `RADIO_HA_ENTITY`) and the Home Assistant token they used. The radio's music, track display and buttons now come from techo5-jvc-player on the Echo, which also runs the Go bridge. On a host that still has the old part, `jvc2mqtt-install` stops and removes it once: the `jvc2mqtt-radio-*` services, the Squeezelite settings and stop-order drop-in, BlueALSA, the old settings in the config, and `/etc/jvc2mqtt/ha-token`. The one-time move from the Odroid repo's config is gone too (every board has done it). `--configure` now asks for Home Assistant's address with the MQTT questions. README and CLAUDE.md describe the Echo setup, and say the Go bridge has run on the real radio since 2026-12-18.
  After merging: on the Odroid, `ssh -t root@192.168.1.127 jvc2mqtt-install` once. Then revoke the old token in Home Assistant (your profile → Security → Long-lived access tokens; the one the radio's display used). Nothing changes on the Echo.

- **Shutting down no longer waits 90 seconds for Squeezelite.** On the Odroid a reboot could sit at "A stop job is running for squeezelite.service" for 90 s. Squeezelite plays into BlueALSA, but nothing ordered them, so at shutdown BlueALSA could stop first; Squeezelite then hung on its dead audio device until systemd killed it. The installer now adds `/etc/systemd/system/squeezelite.service.d/zz-stop-before-bluealsa.conf`: Squeezelite stops before BlueALSA and Bluetooth, and its stop timeout is 10 s instead of 90 s. Turning radio audio off removes the file again. I reproduced the 90 s once by stopping BlueALSA first; the fix is not yet seen on a real shutdown with music playing.
  After merging: on the board run `jvc2mqtt-install` (the garage board already has the same file from a manual fix; the installer rewrites it).
- **The repository moved to the `HomeAssDonkey` GitHub organisation.** Links and clone addresses in this repo now use `HomeAssDonkey/…` instead of `A7QG59F2/…`. The old addresses still redirect, so nothing breaks in the meantime.
  After merging: nothing required. To use the new address, update the repo URL on the board that runs the installer.

- **A Go version of the bridge** (`cmd/jvc2mqtt`): one program with nothing to install beside it, so it
  can also run on an Echo with TECHO5 and keep the radio's controls on the same device that plays to it.
  Same settings, topics and entities as the Python bridge. Against a simulated radio
  (`test/compare.sh`), both send exactly the same to MQTT and to the radio. Not run on the real radio yet.
  After merging: nothing changes on the Odroid; the Python bridge stays. To try the Go one, see *The Go
  version of the bridge* in the README, and stop the Python one first.
- New entity, **Volume percent** (`number.<prefix>_volume_percent`): the radio's volume as 0–100. Music
  Assistant can use it as the radio player's volume, so its volume (and Winamp's in Brassworks) turns
  the radio itself. The old Volume (0–50) is unchanged.
  After merging: on the Odroid, update the checkout and run `jvc2mqtt-install`, then follow *The
  player's volume = the radio's volume* in the README. Tested against a pretend radio, not the real one.
- `BT_ADAPTER` can now be the adapter's address (`AA:BB:CC:DD:EE:FF`) as well as a name like `hci0`.
  Linux can renumber adapters after a replug, a USB drop or a reboot; an address keeps pointing at the
  same one. The installer and `jvc2mqtt-check` also find the adapter on kernels where they wrongly
  reported none.
  After merging: on the Odroid, update the checkout and run `jvc2mqtt-install`. With two adapters
  plugged in, set `BT_ADAPTER` to the address of the one paired with the radio.
- Fix: the bridge now really uses `BT_ADAPTER`. It read the adapter's address from a file some kernels
  (including the Odroid's) don't have, then used whichever adapter Linux picked; with a second adapter
  plugged in, the controls went through the wrong one. If the adapter is missing it now says so and waits.
- Fix: the radio's media player is registered again after the adapter disappears and comes back
  (replug, driver reload), so the display and buttons keep working.
- Fix: `radio connected` and the Connected sensor only come on when the radio answers. A link it ignores
  is closed and opened again.
  After merging: on the Odroid, update the checkout and run `jvc2mqtt-install`.
- Fix: the radio link no longer drops when a message contains the byte `7c`. The bridge and `jvc-probe`
  now escape it. Before, while Bluetooth audio played (the radio sends about one message a second), the
  link dropped every couple of minutes with "Connection reset by peer".
  After merging: on the Odroid, update the checkout and run `jvc2mqtt-install`, which updates the code
  and restarts the bridge.
- CLAUDE.md spells out the coworker workflow (branch + PR, Adam merges, Home Assistant changes arrive as files).
  After merging: nothing.
- No Claude Code `.claude/settings.json` in this public repo. CLAUDE.md now tells Claude to ask, in each session that needs to push, whether to add the git-push rule. Every PR now carries a changelog entry (see CLAUDE.md).
  After merging: nothing.

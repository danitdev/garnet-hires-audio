# Poweramp 192 kHz / 24-bit Wired Output Fix

## Summary

Poweramp on this HyperOS build has a saved `athd` (AudioTrack-HD / MIUI Hi-Res) headset profile at 192 kHz / 24-bit, but it does not use it while `ro.miui.ui.version.code` is the stock value `816`.

Setting:

```sh
resetprop ro.miui.ui.version.code 11
```

makes Poweramp select its existing DIRECT 192 kHz / 24-bit path to the wired headset.

No XML overlay is needed for Poweramp. The live policy already contains a `direct_pcm` profile at 192 kHz / 24-bit and the wired routes already include it.

## Evidence

### Stock property `816`

The wired headset was on the shared MIXER path:

```text
Output thread AudioOut_25, type 0 (MIXER)
Standby: no
Sample rate: 48000 Hz
HAL format: 0x6 (AUDIO_FORMAT_PCM_24_BIT_PACKED)
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
AudioStreamOut flags 0x8 (AUDIO_OUTPUT_FLAG_DEEP_BUFFER)
```

Saved dump: `dumps/baseline_af_816.txt`.

### Property `11`

Poweramp moved to the DIRECT path:

```text
Output thread AudioOut_6D, type 1 (DIRECT)
Standby: no
Sample rate: 192000 Hz
HAL format: 0x6 (AUDIO_FORMAT_PCM_24_BIT_PACKED)
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
AudioStreamOut flags 0x1 (AUDIO_OUTPUT_FLAG_DIRECT)
Active track UID: 10523 = com.maxmpz.audioplayer
```

Saved dump: `dumps/af_11_playing.txt`.

The old MIXER thread `AudioOut_25` became `Standby: yes`; Poweramp moved to the active DIRECT thread.

This proves the AudioFlinger/HAL stream is configured at 192 kHz / 24-bit PCM to the wired headset. It does **not** prove the analog DAC/codec is electrically outputting 192 kHz.

## The property script

Local file:

```text
scripts/poweramp/garnet_poweramp_miui_hires_v1.txt
```

Phone copy:

```text
/data/local/tmp/garnet_poweramp_miui_hires_v1.sh
```

Modes:

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh inspect'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh apply'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restart'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh verify'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh capture'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restore'
```

Behavior:

- `inspect`: read-only property, package, UID, `resetprop`, and active wired AudioFlinger summary.
- `apply`: requires root and `resetprop`; saves the original property; sets `ro.miui.ui.version.code=11`; force-stops and relaunches Poweramp.
- `restart`: force-stops and relaunches Poweramp only.
- `verify`: captures AF/AP/audio dumps, analyzes the active wired output, and returns:
  - `0` PASS
  - `10` NOT PASS
  - `11` INCONCLUSIVE
  - `1` error
- `capture`: saves diagnostics under `/sdcard/GarnetPowerampHiRes_<timestamp>/`.
- `restore`: returns the property to the saved original (default `816`) and restarts Poweramp.

Safety boundaries:

- Does not modify `audio_policy_configuration.xml`.
- Does not bind-mount anything.
- Does not restart audioserver.
- Does not edit Poweramp app data or settings.
- Does not write to vendor/system/boot partitions.
- Runtime-only and reversible.

## KernelSU module

Installed on the phone:

```text
/data/adb/modules/poweramp_hires/
```

Contents:

```text
module.prop
post-fs-data.sh
service.sh
```

`post-fs-data.sh`:

```sh
#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop
"$RP" ro.miui.ui.version.code 11
echo "$(date) post-fs-data code=$(getprop ro.miui.ui.version.code)" >> /data/local/tmp/poweramp_hires_module.log
```

`service.sh`:

```sh
#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
  sleep 1
  i=$((i+1))
done
"$RP" ro.miui.ui.version.code 11
am force-stop com.maxmpz.audioplayer 2>/dev/null
echo "$(date) service code=$(getprop ro.miui.ui.version.code)" >> /data/local/tmp/poweramp_hires_module.log
```

Module log observed:

```text
Sun Dec 13 11:02:45 +0330 2026 post-fs-data code=11
Sun Dec 13 11:02:45 +0330 2026 service code=11
```

The test installer is:

```text
scripts/poweramp/module_install_test.sh
```

It installs the module, resets the property to `816`, runs `ksud post-fs-data`, and runs `ksud services` to prove the module works.

## GhostLock stage hook

The GhostLock/KernelSU stage script on the phone is:

```text
/data/local/tmp/ksu_stage.sh
```

It was patched so that after a successful `ksu` handoff it asks KernelSU to process installed modules:

```sh
poweramp_hires_apply() {
  [ "${hr_target:-}" = "ksu" ] || return 0
  [ "${hr_ready:-0}" -eq 1 ] || return 0
  [ -x /data/adb/ksud ] || return 0
  handoff_log "[*] poweramp_hires: ksud post-fs-data/services"
  timeout 15 /data/adb/ksud post-fs-data >>"${LOG:-/dev/null}" 2>&1
  timeout 15 /data/adb/ksud services >>"${LOG:-/dev/null}" 2>&1
  return 0
}
```

The call is placed immediately before `handoff_before_restore` in `handoff_run`:

```sh
HANDOFF_TARGETS
  poweramp_hires_apply
  handoff_before_restore
```

Files:

- Patched local copy: `scripts/stage/ksu_stage_patched.sh`
- Original local copy: `scripts/stage/ksu_stage_original.sh`
- Phone backup: `/data/local/tmp/ksu_stage.sh.bak.poweramp_hires`

Validation performed:

- Local `sh -n`: OK.
- Phone `sh -n /data/local/tmp/ksu_stage.sh`: OK.
- `grep` confirms `poweramp_hires_apply()` and the call site.
- Module processing was tested manually with `ksud post-fs-data` / `ksud services`; the property changed from `816` to `11`.

## What “permanent” means here

With a locked bootloader and temporary root, a true boot-persistent `ro.*` change is not possible. The property still resets to `816` on reboot.

The current setup is automatic **after each successful GhostLock/KernelSU handoff**:

1. Reboot.
2. Trigger GhostLock temporary root.
3. The stage hook calls `ksud post-fs-data` and `ksud services`.
4. The `poweramp_hires` module sets `ro.miui.ui.version.code=11`.
5. Poweramp starts and uses its `athd` DIRECT 192 kHz / 24-bit path.

This behavior has **not yet been exercised through a fresh reboot + handoff**. Verify after the next reboot:

```sh
su -c 'getprop ro.miui.ui.version.code'
su -c 'cat /data/local/tmp/poweramp_hires_module.log'
su -c 'grep -n poweramp_hires_apply /data/local/tmp/ksu_stage.sh'
```

Expected: property `11`, a new `post-fs-data code=11` line, and the hook present.

If the GhostLock app regenerates `/data/local/tmp/ksu_stage.sh`, the hook may be overwritten. The KernelSU module remains installed; run `ksud post-fs-data` manually or re-apply the stage hook.

## Restore / disable

Restore the property for the current session:

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restore'
```

Disable automatic re-application:

```sh
su -c 'touch /data/adb/modules/poweramp_hires/disable'
su -c 'cp /data/local/tmp/ksu_stage.sh.bak.poweramp_hires /data/local/tmp/ksu_stage.sh'
su -c 'chmod 755 /data/local/tmp/ksu_stage.sh'
```

Then reboot. Stock `816` returns.

## Caveats

- The property is ROM-wide. It may affect other MIUI/HyperOS components that read the MIUI version code.
- The property is runtime-only and reversible by `restore` or reboot.
- AudioFlinger/HAL 192 kHz is not analog-DAC proof.
- This fix is Poweramp-specific. It does not make Foobar2000 or the shared MIXER run at 192 kHz.
- The old XML overlay is unrelated and unsafe; do not use it.

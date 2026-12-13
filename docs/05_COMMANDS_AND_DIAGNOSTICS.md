# Commands and Diagnostics

## ADB path on this PC

```powershell
$adb="$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
```

Prefer `-d` when only one device is connected (or pass your own serial):

```powershell
& $adb -d shell getprop ro.product.device
```

## Device / build checks

```sh
getprop ro.product.model
getprop ro.product.device
getprop ro.build.version.release
getprop ro.build.version.sdk
getprop ro.miui.ui.version.code
getprop ro.miui.ui.version.name
getprop ro.mi.os.version.code
getprop ro.mi.os.version.name
getprop aaudio.mmap_policy
getprop aaudio.mmap_exclusive_policy
```

## Root check

```sh
su -c id
su -c 'getprop ro.miui.ui.version.code'
```

Expected root context in this setup:

```text
uid=0(root) gid=0(root) groups=0(root) context=u:r:ksu:s0
```

## Poweramp property script

Phone path:

```text
/data/local/tmp/garnet_poweramp_miui_hires_v1.sh
```

Commands:

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh inspect'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh apply'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restart'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh verify'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh capture'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restore'
```

`verify` exit codes:

```text
0   PASS
10  NOT PASS
11  INCONCLUSIVE
1   error
```

## KernelSU module checks

Module path:

```text
/data/adb/modules/poweramp_hires
```

Check files:

```sh
su -c 'ls -l /data/adb/modules/poweramp_hires'
su -c 'cat /data/adb/modules/poweramp_hires/module.prop'
```

Check the module log:

```sh
su -c 'cat /data/local/tmp/poweramp_hires_module.log'
```

Expected lines:

```text
... post-fs-data code=11
... service code=11
```

Run module processing manually:

```sh
su -c 'ksud post-fs-data'
su -c 'ksud services'
su -c 'getprop ro.miui.ui.version.code'
```

## GhostLock stage hook checks

```sh
su -c 'grep -n poweramp_hires_apply /data/local/tmp/ksu_stage.sh'
su -c 'ls -l /data/local/tmp/ksu_stage.sh /data/local/tmp/ksu_stage.sh.bak.poweramp_hires'
```

Expected:

```text
42:poweramp_hires_apply() {
398:  poweramp_hires_apply
```

After a fresh reboot and root handoff, check:

```sh
su -c 'getprop ro.miui.ui.version.code'
su -c 'cat /data/local/tmp/poweramp_hires_module.log'
```

If the hook is missing, the GhostLock app may have regenerated the stage script. Restore the patched copy or re-apply the hook.

## AudioFlinger / AudioPolicy dumps

Capture locally:

```powershell
$adb="$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb -d exec-out dumpsys media.audio_flinger | Set-Content -Path '.\dumps\af_current.txt' -Encoding utf8
& $adb -d exec-out dumpsys media.audio_policy | Set-Content -Path '.\dumps\ap_current.txt' -Encoding utf8
& $adb -d exec-out dumpsys audio | Set-Content -Path '.\dumps\audio_current.txt' -Encoding utf8
```

Quick wired-thread view:

```powershell
& $adb -d shell "dumpsys media.audio_flinger | grep -n -E 'Output thread|Standby:|Sample rate:|HAL format:|Output devices:|AudioStreamOut|Tracks of which'"
```

Decisive values:

- `Output thread ... type 0 (MIXER)` + `Sample rate: 48000 Hz` = shared mixer, resampling to 48 kHz.
- `Output thread ... type 1 (DIRECT)` + `Sample rate: 192000 Hz` = direct stream.
- `Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)` or `0x8 (WIRED_HEADPHONE)` = wired.
- `AudioStreamOut flags 0x8 (DEEP_BUFFER)` = shared deep buffer.
- `AudioStreamOut flags 0x1 (DIRECT)` = direct.

## Foobar2000 checks

Package:

```sh
pm list packages | grep -i foobar
dumpsys package com.foobar2000.foobar2000 | grep -E 'versionName=|versionCode=|userId='
```

While playing, check:

```sh
dumpsys audio | grep -i -E 'foobar|AAudio|sampleRate'
dumpsys media.audio_flinger
```

A Foobar2000 failure looks like:

```text
Output thread AudioOut_25, type 0 (MIXER)
Sample rate: 48000 Hz
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
flags 0x8 (AUDIO_OUTPUT_FLAG_DEEP_BUFFER)
active track ... 192000 ...
```

The track source is 192 kHz, but the output thread is 48 kHz.

## `aaudio.mmap_policy` test

Set and verify:

```sh
su -c 'setprop aaudio.mmap_policy 3'
getprop aaudio.mmap_policy
```

Restore:

```sh
su -c 'setprop aaudio.mmap_policy 2'
getprop aaudio.mmap_policy
```

The `3` test did not move Foobar2000 to 192 kHz. Current value is `2`.

## Policy XML

Pull the live policy:

```powershell
& $adb -d pull /vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml 'D:\android-fix-shell\policy\live_audio_policy.xml'
```

Inspect the relevant profiles:

```sh
grep -n -A5 'mixPort name="deep_buffer"' policy/live_audio_policy.xml
grep -n -A5 'mixPort name="mmap_no_irq_out"' policy/live_audio_policy.xml
grep -n -A15 'mixPort name="direct_pcm"' policy/live_audio_policy.xml
grep -n -A4 'devicePort tagName="Wired Headset"' policy/live_audio_policy.xml
grep -n -A4 'devicePort tagName="Wired Headphones"' policy/live_audio_policy.xml
grep -n -A3 'route type="mix" sink="Wired Headset"' policy/live_audio_policy.xml
```

## Guarded XML overlay test (not run)

The old three-mixer overlay must not be used. If a `deep_buffer`-only test is ever run:

1. Back up the original XML.
2. Patch only `deep_buffer` and the two wired devicePorts.
3. Bind-mount the patched file.
4. Restart audioserver.
5. Verify stable audioserver and a 192 kHz wired output thread.
6. On any failure, unmount and restart audioserver.
7. If audioserver still fails, reboot. The bind mount is runtime-only.

Do not permanently write to `/vendor`.

## Audioserver recovery

If audioserver crashes or does not restart:

```sh
su -c 'umount /vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml'
su -c 'setprop ctl.restart audioserver'
```

If that fails, reboot. The runtime bind mount disappears on reboot. Do not delete vendor files.

Check:

```sh
pidof audioserver
dumpsys media.audio_flinger | head
dumpsys media.audio_policy | head
logcat -b crash -d -t 300
```

## Capture and pull diagnostics

Poweramp script capture:

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh capture'
```

It prints a path like:

```text
/sdcard/GarnetPowerampHiRes_20261213_105520
```

Pull it:

```powershell
& $adb -d pull /sdcard/GarnetPowerampHiRes_20261213_105520 .
```

## Local script validation

From Git Bash on Windows:

```sh
cd /d/android-fix-shell
sh -n scripts/xml/garnet_hires_mixer_temp_root_v3_3.txt
sh -n scripts/poweramp/module_install_test.sh
sh -n scripts/stage/ksu_stage_patched.sh
sh -n scripts/stage/ksu_stage_original.sh
sh tests/smoke/run.sh
```

Expected smoke result:

```text
Smoke tests: 7 passed, 0 failed
```

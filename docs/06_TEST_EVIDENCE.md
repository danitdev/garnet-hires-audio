# Test Evidence

## Raw dumps in `dumps/`

| File | State | Key finding |
|---|---|---|
| `baseline_af_816.txt` | Poweramp, property `816` | Wired `AudioOut_25` MIXER 48000 Hz, PCM_24_BIT_PACKED, DEEP_BUFFER |
| `baseline_ap_816.txt` | Poweramp, property `816` | Audio policy snapshot |
| `af_11_playing.txt` | Poweramp, property `11` | Wired `AudioOut_6D` DIRECT 192000 Hz, PCM_24_BIT_PACKED |
| `ap_11_playing.txt` | Poweramp, property `11` | Audio policy snapshot |
| `af_foobar.txt` | Foobar2000 playing | Wired `AudioOut_25` MIXER 48000 Hz; Foobar track source 192000 |
| `ap_foobar.txt` | Foobar2000 playing | Audio policy snapshot |
| `audio_foobar.txt` | Foobar2000 playing | UID 10395, AAudio, sampleRate=192000 |
| `af_foobar_mmap.txt` | After `aaudio.mmap_policy=3` | Still MIXER 48000 Hz |
| `af_foobar_mmap2.txt` | After relaunch | Still MIXER 48000 Hz; Foobar track 192000 source |

## Poweramp baseline at property 816

```text
Output thread AudioOut_25, type 0 (MIXER)
Standby: no
Sample rate: 48000 Hz
HAL format: 0x6 (AUDIO_FORMAT_PCM_24_BIT_PACKED)
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
AudioStreamOut flags 0x8 (AUDIO_OUTPUT_FLAG_DEEP_BUFFER)
```

## Poweramp at property 11

```text
Output thread AudioOut_6D, type 1 (DIRECT)
Standby: no
Sample rate: 192000 Hz
HAL format: 0x6 (AUDIO_FORMAT_PCM_24_BIT_PACKED)
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
AudioStreamOut flags 0x1 (AUDIO_OUTPUT_FLAG_DIRECT)
Active track UID: 10523 = com.maxmpz.audioplayer
```

The old MIXER thread `AudioOut_25` became `Standby: yes`.

## Foobar2000

Package:

```text
com.foobar2000.foobar2000
versionName=2.26.3
versionCode=1185
uid=10395
```

`dumpsys audio`:

```text
new player piid:159 uid/pid:10395/31441 package:com.foobar2000.foobar2000 type:AAudio
format update: FormatInfo{isSpatialized=false, channelMask=0x3, sampleRate=192000}
device updated deviceIds:[34]
event:started
```

AudioFlinger:

```text
Output thread AudioOut_25, type 0 (MIXER)
Standby: no
Sample rate: 48000 Hz
HAL format: 0x6 (AUDIO_FORMAT_PCM_24_BIT_PACKED)
Output devices: 0x4 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
AudioStreamOut flags 0x8 (AUDIO_OUTPUT_FLAG_DEEP_BUFFER)

2 Tracks of which 1 are active
68 yes 31441/10395 ... 192000 ...
```

Interpretation: the app source is 192 kHz, but the actual wired output thread is 48 kHz. AudioFlinger is resampling down.

The only 192 kHz DIRECT thread in this dump has empty device types and no Foobar2000 UID; it is not Foobar2000's wired output.

## `aaudio.mmap_policy` test

Before:

```text
aaudio.mmap_policy=2
aaudio.mmap_exclusive_policy=2
aaudio.hw_burst_min_usec=2000
```

Test:

```sh
setprop aaudio.mmap_policy 3
```

Foobar2000 was force-stopped and relaunched. The fresh AF dump still showed:

```text
AudioOut_25 MIXER 48000 Hz
PCM_24_BIT_PACKED
WIRED_HEADSET
DEEP_BUFFER
```

The property was restored:

```sh
setprop aaudio.mmap_policy 2
```

Current value: `2`.

## Live policy excerpts

File: `policy/live_audio_policy.xml`.

### deep_buffer

```xml
<mixPort name="deep_buffer" role="source"
        flags="AUDIO_OUTPUT_FLAG_DEEP_BUFFER">
    <profile name="" format="AUDIO_FORMAT_PCM_24_BIT_PACKED"
             samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
</mixPort>
```

### mmap_no_irq_out

```xml
<mixPort name="mmap_no_irq_out" role="source" flags="AUDIO_OUTPUT_FLAG_DIRECT AUDIO_OUTPUT_FLAG_MMAP_NOIRQ">
    <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
             samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
</mixPort>
```

### direct_pcm

```xml
<mixPort name="direct_pcm" role="source"
        flags="AUDIO_OUTPUT_FLAG_DIRECT">
    <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
             samplingRates="8000 ... 192000" .../>
    <profile name="" format="AUDIO_FORMAT_PCM_8_24_BIT"
             samplingRates="8000 ... 192000 352800 384000" .../>
    <profile name="" format="AUDIO_FORMAT_PCM_24_BIT_PACKED"
             samplingRates="8000 ... 192000 352800 384000" .../>
    <profile name="" format="AUDIO_FORMAT_PCM_32_BIT"
             samplingRates="8000 ... 192000 352800 384000" .../>
</mixPort>
```

### Wired devicePorts

```xml
<devicePort tagName="Wired Headset" type="AUDIO_DEVICE_OUT_WIRED_HEADSET" role="sink">
    <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
             samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
</devicePort>
<devicePort tagName="Wired Headphones" type="AUDIO_DEVICE_OUT_WIRED_HEADPHONE" role="sink">
    <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
             samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
</devicePort>
```

### Wired routes

```xml
<route type="mix" sink="Wired Headset"
       sources="primary output,raw,deep_buffer,direct_pcm,compressed_offload,voip_rx,mmap_no_irq_out,haptics output"/>
<route type="mix" sink="Wired Headphones"
       sources="primary output,raw,deep_buffer,direct_pcm,compressed_offload,voip_rx,mmap_no_irq_out,haptics output"/>
```

## Module and stage hook

Module path:

```text
/data/adb/modules/poweramp_hires
```

Module log:

```text
Sun Dec 13 11:02:45 +0330 2026 post-fs-data code=11
Sun Dec 13 11:02:45 +0330 2026 service code=11
```

Stage hook:

```text
42:poweramp_hires_apply() {
46:  handoff_log "[*] poweramp_hires: ksud post-fs-data/services"
47:  timeout 15 /data/adb/ksud post-fs-data ...
48:  timeout 15 /data/adb/ksud services ...
398:  poweramp_hires_apply
```

Phone sizes:

```text
16940 /data/local/tmp/ksu_stage.sh
16345 /data/local/tmp/ksu_stage.sh.bak.poweramp_hires
```

## Local validation after cleanup

```text
SH_N_ALL_OK
PASS: inspect shows target profiles
PASS: capture wrote diagnostics
PASS: verify PASS (headset)
PASS: verify PASS (headphone)
PASS: verify NOT PASS
PASS: verify INCONCLUSIVE
PASS: install refused by default

Smoke tests: 7 passed, 0 failed
```

`sh -n` passed for:

- `scripts/xml/garnet_hires_mixer_temp_root_v3_3.txt`
- `scripts/poweramp/module_install_test.sh`
- `scripts/stage/ksu_stage_patched.sh`
- `scripts/stage/ksu_stage_original.sh`

## What is proven vs not proven

Proven:

- At `ro.miui.ui.version.code=816`, Poweramp's wired output is MIXER 48 kHz / 24-bit DEEP_BUFFER.
- At `ro.miui.ui.version.code=11`, Poweramp's wired output is DIRECT 192 kHz / 24-bit PCM, UID 10523.
- Foobar2000 is on the 48 kHz deep-buffer MIXER, with a 192 kHz source track.
- `aaudio.mmap_policy=3` did not change Foobar2000's output path.
- The KernelSU module sets the property to 11 when `ksud post-fs-data` / `ksud services` are invoked.
- The stage hook is syntactically valid and placed before `handoff_before_restore`.

Not proven:

- That the stage hook runs automatically through a fresh reboot + GhostLock handoff. It is expected, but not yet exercised end-to-end.
- That the built-in 3.5 mm codec/DAC outputs true 192 kHz analog.
- That changing `deep_buffer` to 192 kHz will work. It has not been tested and may crash audioserver.
- That Foobar2000 can be made to use `direct_pcm` through app settings.

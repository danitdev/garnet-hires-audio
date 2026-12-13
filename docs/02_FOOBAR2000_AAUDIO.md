# Foobar2000 / AAudio 192 kHz Analysis

## Summary

Foobar2000 is decoding a 192 kHz source, but Android is not outputting 192 kHz to the wired headset.

The active output is the shared `deep_buffer` MIXER at **48 kHz / 24-bit**. AudioFlinger is downsampling 192 kHz → 48 kHz.

The MIUI property fix that works for Poweramp does **not** help Foobar2000, because Foobar2000 uses AAudio and the shared mixer, not Poweramp's `athd` DIRECT driver.

## Live evidence

Foobar2000:

```text
package: com.foobar2000.foobar2000
versionName: 2.26.3
versionCode: 1185
uid: 10395
pid: 31441
player type: AAudio
sampleRate=192000
channelMask=0x3 (stereo)
deviceIds:[34]
```

Actual wired output:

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

The track's **source** rate is 192 kHz, but the **output thread** is 48 kHz. The only 192 kHz DIRECT thread in the dump has empty device types and no Foobar2000 UID; it is not Foobar2000's wired output.

Saved dumps:

- `dumps/af_foobar_mmap2.txt`
- `dumps/audio_foobar.txt`
- `dumps/af_foobar.txt`
- `dumps/ap_foobar.txt`

## `aaudio.mmap_policy` test

Initial properties:

```text
aaudio.mmap_policy=2
aaudio.mmap_exclusive_policy=2
aaudio.hw_burst_min_usec=2000
```

Test:

1. Set `aaudio.mmap_policy=3`.
2. Force-stop and relaunch Foobar2000.
3. Play a 192 kHz / 24-bit FLAC.
4. Capture AudioFlinger.

Result: Foobar2000 still used `AudioOut_25` MIXER at 48 kHz. The MMAP policy did not move it to a 192 kHz path.

The property was restored:

```sh
su -c 'setprop aaudio.mmap_policy 2'
```

Current value: `aaudio.mmap_policy=2`.

## Why this happens

The live policy (`policy/live_audio_policy.xml`) has these relevant profiles:

| Port | Flags | Format | Sampling rates |
|---|---|---|---|
| `deep_buffer` | `AUDIO_OUTPUT_FLAG_DEEP_BUFFER` | `PCM_24_BIT_PACKED` | `48000` only |
| `mmap_no_irq_out` | `DIRECT \| MMAP_NOIRQ` | `PCM_16_BIT` | `48000` only |
| `primary output` | primary | 48 kHz only | `48000` only |
| `raw` | raw | 48 kHz only | `48000` only |
| `direct_pcm` | `AUDIO_OUTPUT_FLAG_DIRECT` | PCM16 / PCM_8_24 / PCM_24_BIT_PACKED / PCM_32 | includes 192000, and 352800/384000 for 24/32-bit |
| `Wired Headset` devicePort | sink | `PCM_16_BIT` | `48000` only |
| `Wired Headphones` devicePort | sink | `PCM_16_BIT` | `48000` only |

Wired routes already include:

```text
primary output,raw,deep_buffer,direct_pcm,compressed_offload,voip_rx,mmap_no_irq_out,haptics output
```

So `direct_pcm` at 192 kHz / 24-bit already exists and is routed to wired headset/headphones. Poweramp uses it after the MIUI property gate. Foobar2000 does not request it; AAudio chooses the shared mixer, and the mixer profile it uses (`deep_buffer`) advertises only 48 kHz.

## Proposed targeted fix (not tested)

The smallest Android-side change that could make Foobar2000/AAudio output 192 kHz is:

1. Change `deep_buffer` to:

   ```xml
   <profile name="" format="AUDIO_FORMAT_PCM_24_BIT_PACKED"
            samplingRates="48000 96000 192000"
            channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
   ```

2. Add a PCM24 / 192 kHz profile to `Wired Headset`:

   ```xml
   <profile name="" format="AUDIO_FORMAT_PCM_24_BIT_PACKED"
            samplingRates="48000 96000 192000"
            channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
   ```

3. Add the same profile to `Wired Headphones`.

Do **not** change `primary output` or `raw`. The old overlay changed all three mixer profiles and added a devicePort profile; that combination caused the audioserver SIGABRT.

Optional second stage: extend `mmap_no_irq_out` to PCM24/192k and test `aaudio.mmap_policy=3` again. Only do this if the `deep_buffer` change does not work.

## Risk

The Qualcomm HAL may not support 192 kHz on the `deep_buffer` path. If it rejects the profile, audioserver can crash with:

```text
Error frame size was 0 but must be greater than zero
```

Therefore this must be a guarded bind-mount test:

- back up the original XML
- patch only `deep_buffer` and the two wired devicePorts
- bind-mount the patched file
- restart audioserver
- verify stable audioserver and a 192 kHz wired output thread
- automatically unmount and restart audioserver on failure
- reboot as the final recovery (the mount is runtime-only)

This test has **not** been run yet.

## Alternative if the XML test fails

- Use a player that explicitly requests direct/exclusive output, such as USB Audio Player PRO or Neutron.
- Use a USB DAC, which bypasses the phone's 3.5 mm codec and the Android mixer.
- Use Poweramp with the MIUI property fix, which is already proven on the DIRECT path.
- Do not use the old three-mixer XML overlay.

## Important distinction

Foobar2000 showing `192000` in its UI or in `dumpsys audio` means the app/source stream is 192 kHz. It does not mean the wired output thread is 192 kHz. The output thread rate (`Sample rate: 48000 Hz`) is the decisive value.

And even a 192 kHz AudioFlinger thread does not prove the analog DAC is outputting 192 kHz. That still needs measurement or a DAC indicator.

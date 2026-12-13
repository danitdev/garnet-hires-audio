# XML Overlay Investigation

## Original problem

The wired 3.5 mm output appeared limited to 48 kHz / 24-bit even when playing 192 kHz / 24-bit FLAC.

The first hypothesis was that the audio policy XML advertised only 48 kHz for the shared MIXER profiles, so AudioFlinger always created a 48 kHz mixer thread.

That hypothesis was partly true for the shared mixer, but the eventual working fix was not an XML overlay. It was the Poweramp-specific MIUI property gate.

## How Android selects the output sample rate

For normal shared playback:

1. AudioPolicyManager chooses an output device and an output profile based on the audio attributes, strategy, route, and current device.
2. AudioFlinger creates or reuses a MIXER output thread for that profile.
3. The MIXER thread runs at the sample rate advertised by the selected output profile (for example, 48 kHz).
4. Tracks with other source rates are resampled to the mixer rate.
5. The HAL opens the output stream at the mixer rate.

For DIRECT or offload playback:

1. The app must request a direct/offload stream.
2. AudioPolicyManager must find a matching DIRECT output profile and route.
3. AudioFlinger bypasses the shared mixer and sends the stream at the requested/source rate.
4. The HAL must support that format and rate.

Changing `samplingRates` in a policy profile changes what the framework advertises. It does **not** make the Qualcomm HAL, codec, or analog DAC support a rate. If the HAL rejects the profile, audioserver can crash.

## What the old overlay changed

The v1/v2/v3/v3.1/v3.2 scripts changed the `samplingRates` of three MIXER profiles:

- `primary output`
- `raw`
- `deep_buffer`

from `48000` to `48000,96000,192000`.

Later drafts also added an out-of-scope PCM24 profile to a `devicePort`.

This was too broad. It forced the shared mixer/HAL into rate combinations that the device did not handle correctly.

## The crash

After the overlay, audioserver repeatedly crashed with:

```text
Error frame size was 0 but must be greater than zero
```

The crash was severe enough that v4 disabled `install` entirely and focused on read-only diagnostics, capture, stable-restart checks, and guarded rollback.

The overlay is abandoned. Do not use it.

## v3.2 / v3.3 / v4 safety work

The later scripts improved safety:

- robust XML parsing for comments, CDATA, multi-line tags, quotes, and attribute order
- exactly one target profile per name
- masked diff to prove only the intended rates changed
- original backup that is never overwritten
- real-path/SELinux metadata handling
- namespace re-exec for install/rollback
- signal/EXIT traps that unmount and restart audioserver
- stable audioserver restart checks
- `collect_dumps` returning status instead of dying
- verification for `WIRED_HEADSET` and `WIRED_HEADPHONE`
- PASS / NOT PASS / INCONCLUSIVE exit codes
- `install` disabled by default, gated behind explicit risk acceptance

Local file:

```text
scripts/xml/garnet_hires_mixer_temp_root_v3_3.txt
```

Old drafts:

```text
scripts/xml/archive/garnet_hires_mixer_temp_root_v3.sh
scripts/xml/archive/garnet_hires_mixer_temp_root_v3_1.sh
scripts/xml/archive/garnet_hires_mixer_temp_root_v3_2.sh
```

The v3.3 script still enforces the old three-mixer scope. It is not the right tool for a `deep_buffer`-only test without modification.

## Live policy findings

The live policy was pulled to:

```text
policy/live_audio_policy.xml
```

Key facts:

- `direct_pcm` already advertises DIRECT PCM_16, PCM_8_24, PCM_24_BIT_PACKED, and PCM_32 at 192 kHz. The 24/32-bit profiles also include 352.8 kHz and 384 kHz.
- The wired headset and wired headphone routes already include `direct_pcm`.
- `deep_buffer` is PCM_24_BIT_PACKED at 48 kHz only.
- `mmap_no_irq_out` is PCM_16_BIT at 48 kHz only.
- `primary output` and `raw` are 48 kHz only.
- The wired devicePorts list PCM_16 at 48 kHz only, but the `direct_pcm` route still works.

This proves an XML overlay is **not** needed for Poweramp. The missing piece was Poweramp's MIUI property check, not the XML.

## Why Foobar2000 still fails

Foobar2000 uses AAudio through the shared mixer. It does not request `direct_pcm`.

The mixer profile it uses is `deep_buffer`, which advertises only 48 kHz. So Foobar2000's 192 kHz source is downsampled to 48 kHz.

The MIUI property does not change `deep_buffer`; it only changes Poweramp's app-side driver selection.

## The only targeted XML experiment left

If you want to try an XML change for Foobar2000/AAudio, the minimal candidate is:

1. Extend `deep_buffer` to `48000 96000 192000` with PCM_24_BIT_PACKED.
2. Add a PCM24 / 192 kHz profile to the wired headset and wired headphone devicePorts.
3. Leave `primary output` and `raw` untouched.
4. Optionally extend `mmap_no_irq_out` later, only if needed.

This is a hypothesis. It may work, it may be ignored, or it may crash audioserver if the HAL rejects 192 kHz on `deep_buffer`.

It must be tested with a guarded bind mount and automatic rollback. It has not been run.

## Qualcomm HAL / codec limitations

The policy can advertise rates that the HAL cannot actually open. The Qualcomm audio HAL may have separate constraints for:

- deep buffer
- direct PCM
- MMAP
- compressed offload
- wired headset vs speaker

The `direct_pcm` path is proven at 192 kHz / 24-bit for Poweramp. The `deep_buffer` path is not proven at 192 kHz. The earlier SIGABRT is evidence that forcing unsupported combinations can break audioserver.

Also, the built-in 3.5 mm codec/DAC may not output true 192 kHz analog even when the HAL stream is 192 kHz. A USB DAC is the only way to guarantee the analog side.

## Decision

- Do not use the old three-mixer overlay.
- Do not use an XML overlay for Poweramp; the property fix is correct.
- For Foobar2000/AAudio, only consider a `deep_buffer`-only overlay with devicePort PCM24/192k, guarded and reversible.
- Verify with AudioFlinger output thread rate, not the app's displayed rate.
- Keep the analog-DAC caveat explicit.

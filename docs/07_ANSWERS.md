# Answers in Q&A Form

## What actually fixed Poweramp?

Setting:

```sh
resetprop ro.miui.ui.version.code 11
```

At stock `816`, Poweramp's wired output was MIXER 48 kHz / 24-bit DEEP_BUFFER.

At `11`, Poweramp moved to DIRECT 192 kHz / 24-bit PCM to the wired headset, with active track UID `10523` = Poweramp.

The property is ROM-wide and runtime-only.

## Is an XML overlay needed for Poweramp?

No.

The live policy already has:

- `direct_pcm` at 192 kHz / 24-bit
- wired headset and wired headphone routes that include `direct_pcm`

The missing piece was Poweramp's MIUI property gate, not the XML.

## Why did the old XML overlay crash audioserver?

It changed the shared MIXER profiles:

- `primary output`
- `raw`
- `deep_buffer`

and added an out-of-scope devicePort profile.

That forced the shared mixer/HAL into rate combinations it did not handle. Audioserver crashed with:

```text
Error frame size was 0 but must be greater than zero
```

Do not use that overlay.

## Is the property fix permanent?

It is as permanent as this temporary-root setup allows.

- The property itself resets to `816` on reboot.
- A KernelSU module `/data/adb/modules/poweramp_hires` sets it back to `11`.
- The GhostLock stage script was patched to call `ksud post-fs-data` and `ksud services` after a successful KernelSU handoff.
- Therefore it should re-apply automatically after every root handoff.

The automatic end-to-end behavior has not yet been tested through a fresh reboot + handoff. Check the module log after the next handoff.

True boot persistence would require an unlocked bootloader or persistent root.

## Does this prove the 3.5 mm jack is outputting 192 kHz analog?

No.

It proves the AudioFlinger/HAL stream is configured at 192 kHz / 24-bit PCM to the wired headset.

It does not prove the physical DAC/codec is electrically outputting 192 kHz. That needs measurement or a DAC indicator.

## Why doesn't Foobar2000 get 192 kHz?

Foobar2000 uses AAudio through the shared mixer. Its source is 192 kHz, but the output thread is:

```text
AudioOut_25, type 0 (MIXER)
Sample rate: 48000 Hz
HAL format: PCM_24_BIT_PACKED
Output devices: WIRED_HEADSET
flags: DEEP_BUFFER
```

AudioFlinger is resampling 192 kHz → 48 kHz.

The MIUI property fix is Poweramp-specific; it does not change the shared mixer profile.

## Did `aaudio.mmap_policy=3` fix Foobar2000?

No.

After setting `aaudio.mmap_policy=3`, force-stopping Foobar2000, and relaunching it, the output was still:

```text
AudioOut_25 MIXER 48000 Hz
DEEP_BUFFER
WIRED_HEADSET
```

The property was restored to `2`.

## What would fix AAudio/Foobar2000?

The targeted candidate is a minimal XML change:

1. Extend `deep_buffer` to `48000 96000 192000` with PCM_24_BIT_PACKED.
2. Add a PCM24 / 192 kHz profile to the `Wired Headset` devicePort.
3. Add the same profile to `Wired Headphones`.
4. Leave `primary output` and `raw` untouched.
5. Optionally extend `mmap_no_irq_out` later.

This is a hypothesis, not a proven fix. It has not been tested.

The Qualcomm HAL may reject 192 kHz on `deep_buffer`, which could crash audioserver. It must be tested with a guarded bind mount and automatic rollback.

## What are the other solutions?

### No root

- Try a player that explicitly requests direct/exclusive output: UAPP, Neutron, HiBy, or Foobar2000 if it has an exclusive mode.
- Try a different Poweramp build (Xiaomi/GetApps or older).
- Use a USB DAC.
- Bluetooth LDAC is only 96 kHz / 24-bit, not 192.

### Root

- Per-app property spoof with LSPosed/Xposed, so only Poweramp sees `11`.
- Current KernelSU module + stage hook.
- Persistent root / Magisk module, with data wipe/warranty/OTA/brick risk.

### XML

- Only the minimal `deep_buffer` + wired devicePort change, guarded.
- Never the old three-mixer overlay.

### App/ROM

- Patch Poweramp APK to remove the MIUI check (not recommended).
- Custom ROM/kernel (bigger project, high risk, uncertain codec benefit).

## How do I restore Poweramp?

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restore'
```

That sets the property back to the saved original (`816` by default).

To stop automatic re-application:

```sh
su -c 'touch /data/adb/modules/poweramp_hires/disable'
su -c 'cp /data/local/tmp/ksu_stage.sh.bak.poweramp_hires /data/local/tmp/ksu_stage.sh'
su -c 'chmod 755 /data/local/tmp/ksu_stage.sh'
```

Then reboot.

## What should I check after the next reboot?

```sh
su -c 'getprop ro.miui.ui.version.code'
su -c 'cat /data/local/tmp/poweramp_hires_module.log'
su -c 'grep -n poweramp_hires_apply /data/local/tmp/ksu_stage.sh'
```

Expected:

- property `11`
- a new `post-fs-data code=11` line
- the stage hook present

If the property is `816`, run the module manually:

```sh
su -c 'ksud post-fs-data'
su -c 'ksud services'
```

Or run:

```sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh apply'
```

## What remains unproven?

- The stage hook has not been exercised through a real reboot + handoff.
- The analog DAC has not been measured at 192 kHz.
- The `deep_buffer` 192 kHz XML change has not been tested.
- Foobar2000 has not been shown to use `direct_pcm` through any app setting.

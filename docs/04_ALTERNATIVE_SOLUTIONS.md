# Alternative Solutions

This is the answer to: **“Is there another solution besides the Poweramp property fix?”**

Yes. They fall into no-root, root-based, XML, and hardware categories.

## Comparison

| Solution | Root needed | Persistence | Risk | Likely result |
|---|---|---|---|---|
| Poweramp property + KernelSU module/hook (current) | Yes, temp root | Automatic after each handoff | Low/medium; ROM-wide property | Proven for Poweramp |
| Direct-output player (UAPP, Neutron, HiBy, Foobar2000 exclusive if available) | No | Per app | Low | May use existing `direct_pcm` 192k/24; needs testing |
| Different Poweramp build (Xiaomi/older) | No | Per app | Low | May avoid the MIUI version gate |
| USB DAC | No | Hardware | Low | Guaranteed 192/24 if the DAC supports it |
| Bluetooth LDAC | No | Hardware | Low | 96 kHz / 24-bit maximum, not 192 |
| Per-app property spoof with LSPosed/Xposed | Yes | Per boot/handoff | Medium | Targeted; avoids ROM-wide property |
| Persistent root / Magisk module | Yes, unlocked bootloader | Boot-persistent | High | Works, but data wipe/warranty/OTA/brick risk |
| `deep_buffer`-only XML overlay | Yes, temp root | Runtime only | Medium/high | Unproven; may crash HAL/audioserver |
| Old three-mixer XML overlay | Yes, temp root | Runtime only | High | Crashes audioserver; do not use |
| Patch Poweramp APK to remove MIUI check | No | Per app version | Medium/legal | Works until update; not recommended |
| Custom ROM/kernel | Unlocked bootloader | Permanent | High | Uncertain; may not change codec limit |

## 1. No-root alternatives

### Direct-output music players

The phone's policy already has `direct_pcm` at 192 kHz / 24-bit and the wired routes already include it. The problem is that Foobar2000's AAudio stream uses the shared `deep_buffer` mixer instead.

Try a player that explicitly requests direct/exclusive output:

- **USB Audio Player PRO (UAPP)**
- **Neutron**
- **HiBy Music**
- **Foobar2000 mobile** only if it has an exclusive/direct output setting

Verify with:

```sh
adb shell dumpsys media.audio_flinger
```

Look for an active wired thread at `192000 Hz`, `type 1 (DIRECT)`, with `PCM_24_BIT_PACKED`. If the player still lands on `AudioOut_25` MIXER at 48000 Hz, it is not using the direct path.

### Different Poweramp build

The installed build is `build-1039-uni`. The universal build checks the MIUI version code. A Xiaomi/GetApps build or an older build may not have that gate.

This is worth testing before changing the system.

### USB DAC

A USB DAC is the cleanest guaranteed 192/24 path:

- bypasses the phone's 3.5 mm codec
- bypasses the MIUI property
- bypasses the Android shared mixer if the player uses USB exclusive output
- no root, no XML, no property

Use UAPP or Poweramp USB output for the best chance of exclusive 192/24.

### Bluetooth

LDAC tops out at 96 kHz / 24-bit. It is not a 192 kHz solution.

## 2. Root-based alternatives

### Per-app property spoof

Instead of changing `ro.miui.ui.version.code` for the whole ROM, an LSPosed/Xposed hook could make only Poweramp see `11`.

Pros:

- targeted
- avoids ROM-wide MIUI/HyperOS side effects

Cons:

- requires LSPosed/Zygisk and root
- harder with temporary KernelSU
- may break after app/ROM updates

### Current KernelSU module + stage hook

This is what is installed now:

- `/data/adb/modules/poweramp_hires`
- patched `/data/local/tmp/ksu_stage.sh`

It re-applies the property after every successful root handoff. This is the closest to “permanent” with temporary root.

### Persistent root / Magisk module

If the bootloader is unlocked and root is persistent, a module can set the property at boot with no handoff needed.

Risks:

- data wipe
- warranty
- OTA failure
- SafetyNet/Play Integrity
- brick risk

Not worth it just for this audio fix unless you already want persistent root.

## 3. XML-only alternative

The only XML change worth considering for Foobar2000/AAudio is **not** the old three-mixer overlay.

Minimal candidate:

- extend `deep_buffer` to `48000 96000 192000` with PCM_24_BIT_PACKED
- add a PCM24 / 192 kHz profile to `Wired Headset`
- add the same profile to `Wired Headphones`
- leave `primary output` and `raw` untouched
- optionally extend `mmap_no_irq_out` later

Why this might work: Foobar2000 is already using `deep_buffer`; giving that profile a 192 kHz rate is the direct fix.

Why it might fail: the Qualcomm HAL may reject 192 kHz on the deep-buffer path, and audioserver may crash.

This must be a guarded bind-mount test with automatic rollback. It has not been run.

The old overlay that changed `primary output`, `raw`, and `deep_buffer` at the same time caused:

```text
Error frame size was 0 but must be greater than zero
```

Do not use it.

## 4. Patching Poweramp

A modified Poweramp APK could remove the MIUI property check.

Pros:

- no system property change

Cons:

- breaks on every app update
- signature/licensing issues
- legal/security concerns
- not recommended

## 5. Custom ROM/kernel

A ROM with a different audio policy/HAL might expose 192 kHz more cleanly.

But:

- requires bootloader unlock
- may not change the codec's real analog limit
- much bigger project
- higher risk

## Recommendation

- **Poweramp:** keep the property + KernelSU module/stage hook.
- **No root:** try UAPP/Neutron first, then a USB DAC.
- **Avoid the ROM-wide property:** try a per-app LSPosed spoof.
- **System-wide XML:** only try the `deep_buffer`-only overlay, with rollback. Do not use the old three-mixer overlay.
- **True boot persistence:** unlock bootloader/persistent root, but accept the risks.

## The unavoidable limitation

AudioFlinger showing 192 kHz proves the Android/HAL stream, not that the 3.5 mm jack is electrically outputting 192 kHz analog.

A USB DAC is the only path that guarantees the analog side.

# Garnet 192 kHz Audio Lab

Notes, scripts and raw evidence from getting **192 kHz / 24-bit wired audio** out of a Redmi Note 13 Pro 5G running stock HyperOS — with a **locked bootloader** and only temporary root.

The short version: one MIUI build property unlocks Poweramp's hi-res path, and everything else in this repo is the trail of evidence (and dead ends) that led there.

| | |
|---|---|
| Device | Redmi Note 13 Pro 5G (`garnet`, model `2312DRA50G`) |
| SoC | Snapdragon 7s Gen 2 |
| ROM | HyperOS `3.0.304.0.WNRMIXM`, Android 16 |
| Bootloader | **Locked** |
| Root | GhostLock / KernelSU — temporary, lost on reboot |
| Output | Built-in 3.5 mm jack |

## Result

Setting `ro.miui.ui.version.code` to `11` makes Poweramp use its `athd` **DIRECT 192 kHz / 24-bit** output path instead of the 48 kHz shared mixer.

```sh
resetprop ro.miui.ui.version.code 11
```

At the stock value `816`, Poweramp played through `MIXER 48 kHz / 24-bit DEEP_BUFFER`. At `11` it went DIRECT 192/24 to the wired headset. No XML changes were needed for Poweramp — the live policy already defines `direct_pcm` at 192/24 for wired routes. The gate was purely the MIUI property check inside the app.

## Status

| Area | Status | Notes |
|---|---|---|
| Poweramp wired 192/24 | **Working** | `ro.miui.ui.version.code=11` → DIRECT 192 kHz / 24-bit. |
| Poweramp persistence | **Auto after root handoff** | KernelSU module `/data/adb/modules/poweramp_hires`; stage hook runs `ksud post-fs-data` / `ksud services`. Not yet tested through a cold reboot + handoff. |
| Foobar2000 / AAudio 192/24 | **Not fixed** | Source is 192 kHz; Android still routes it through the 48 kHz `deep_buffer` MIXER. |
| `aaudio.mmap_policy=3` | **Failed** | Foobar2000 still used `deep_buffer` at 48 kHz. Property restored to `2`. |
| Three-mixer XML overlay | **Unsafe — abandoned** | Crashed audioserver (SIGABRT): `Error frame size was 0 but must be greater than zero`. |
| Deep-buffer-only XML overlay | **Proposed, untested** | Extends `deep_buffer` + wired devicePorts only; leaves `primary output` and `raw` alone. |

Values captured while writing this up:

```text
ro.miui.ui.version.code = 11
aaudio.mmap_policy       = 2
Poweramp                 = build-1039-uni (versionCode 1039009)
Foobar2000               = 2.26.3 (versionCode 1185)
```

## Repository layout

```text
.
├── README.md
├── docs/
│   ├── 01_POWERAMP_FIX.md
│   ├── 02_FOOBAR2000_AAUDIO.md
│   ├── 03_XML_OVERLAY_INVESTIGATION.md
│   ├── 04_ALTERNATIVE_SOLUTIONS.md
│   ├── 05_COMMANDS_AND_DIAGNOSTICS.md
│   ├── 06_TEST_EVIDENCE.md
│   └── 07_ANSWERS.md
├── scripts/
│   ├── poweramp/
│   │   ├── garnet_poweramp_miui_hires_v1.txt   # inspect / apply / verify / restore
│   │   └── module_install_test.sh
│   ├── stage/
│   │   ├── ksu_stage_patched.sh                # adds the KernelSU module hook
│   │   └── ksu_stage_original.sh
│   └── xml/
│       ├── garnet_hires_mixer_temp_root_v3_3.txt
│       └── archive/                            # v3, v3.1, v3.2 (do not use)
├── policy/
│   └── live_audio_policy.xml                   # pulled from the device
├── dumps/
│   ├── baseline_af_816.txt / baseline_ap_816.txt   # stock 816 values
│   ├── af_11_playing.txt / ap_11_playing.txt       # after the property fix
│   ├── af_foobar*.txt / ap_foobar.txt
│   └── audio_foobar.txt
├── tests/
│   └── smoke/run.sh
└── archive/
    ├── handoff/ANDROID_AUDIO_HANDOFF.md
    ├── handoff/ANDROID_AUDIO_HANDOFF_BUNDLE.zip
    └── extracted/                              # v1/v2 scripts from the original bundle
```

## Quick start

The scripts assume a PC with `adb` and a phone with working root. Adjust the `adb` path to your SDK:

```powershell
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
```

Push and run the Poweramp property script on the phone:

```sh
adb push scripts/poweramp/garnet_poweramp_miui_hires_v1.txt /data/local/tmp/garnet_poweramp_miui_hires_v1.sh
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh inspect'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh apply'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh verify'
su -c 'sh /data/local/tmp/garnet_poweramp_miui_hires_v1.sh restore'
```

Verify the automatic module state after a reboot + root handoff:

```sh
su -c 'getprop ro.miui.ui.version.code'
su -c 'cat /data/local/tmp/poweramp_hires_module.log'
su -c 'grep -n poweramp_hires_apply /data/local/tmp/ksu_stage.sh'
```

## Documentation

- [Poweramp fix](docs/01_POWERAMP_FIX.md) — what the property does and how it was found
- [Foobar2000 / AAudio analysis](docs/02_FOOBAR2000_AAUDIO.md) — why 192 kHz collapses to 48 kHz
- [XML overlay investigation](docs/03_XML_OVERLAY_INVESTIGATION.md) — the overlay that killed audioserver
- [Alternative solutions](docs/04_ALTERNATIVE_SOLUTIONS.md) — no-root, root, XML and app-level options
- [Commands and diagnostics](docs/05_COMMANDS_AND_DIAGNOSTICS.md) — dumpsys recipes used throughout
- [Raw test evidence](docs/06_TEST_EVIDENCE.md) — before/after excerpts
- [Q&A](docs/07_ANSWERS.md) — the same findings as direct questions and answers

## Warnings

- **Do not use the old XML overlay.** The version touching `primary output`, `raw` *and* `deep_buffer` crashed audioserver. `scripts/xml/archive/` is kept for the record only.
- AudioFlinger/HAL evidence at 192 kHz is **not** proof that the 3.5 mm codec/DAC is electrically producing 192 kHz analog. That needs a measurement or a DAC indicator.
- The MIUI property is **runtime-only**. It returns to `816` on reboot and is re-applied by the KernelSU module/stage hook once root is re-obtained.
- True boot persistence requires an unlocked bootloader or persistent root, which this device does not have.
- The proposed deep-buffer-only overlay **has never been run**. It needs a guarded bind mount with automatic rollback, because the Qualcomm HAL may reject 192 kHz there.
- Unproven items: the stage hook across a real cold boot, the DAC's analog behavior, and the 192 kHz `deep_buffer` change.

## Disclaimer

Everything here was tested on one device on one ROM build. Rooting, `resetprop` and audio-policy bind mounts can bootloop or crash `audioserver`; recovery may require a wipe. Use at your own risk. Not affiliated with Xiaomi, Poweramp, or Foobar2000.

# Android Audio Output Troubleshooting — AI Handoff

**Prepared:** 2026-12-09  
**Purpose:** Transfer the technical context of the “Fix Android Audio Output” troubleshooting thread to another AI assistant.

## 0. Important scope and provenance note

This is a reconstructed technical handoff, **not a verbatim export of every message** in the earlier ChatGPT conversation. The full historical transcript was not available among the retrievable files for this task. This document consolidates:

- The conversation context currently available about the issue and the device.
- The user’s relevant previously stated device/audio details.
- The saved diagnostic and temporary-root shell scripts associated with this work.
- Related technical research notes that were saved alongside the scripts.

Facts below are marked as **observed/reported**, **script design**, or **not yet confirmed** where that distinction matters. In particular, finding a script in the Library does **not** prove that it was executed successfully on the phone.

The companion ZIP contains the exact saved shell scripts, including both the earlier v1 experiment and the newer v2 revision.

---

## 1. User’s goal

The user wants to make the Redmi Note 13 Pro 5G’s **built-in 3.5 mm analog headphone output** operate at the source file’s high sample rate (especially 192 kHz), rather than being mixed/downsampled to 48 kHz by Android’s normal audio path.

The user specifically asked for a way to do this using **temporary root**, with a buildable explanation and step-by-step commands. The preferred approach is reversible and avoids permanently modifying the vendor/system partitions or requiring an unlocked bootloader.

Target playback format:

- Source file: FLAC, 24-bit / 192 kHz.
- Output of interest: phone’s own wired 3.5 mm jack.
- No separate USB DAC is involved in this problem.

The aim is to establish the **actual sample rate used by the active AudioFlinger/HAL output thread for the wired headset**, not merely confirm that the player decoded a 192 kHz file.

## 2. Device and software context

Reported device information:

| Item | Value |
|---|---|
| Device | Redmi Note 13 Pro 5G |
| Device codename | `garnet` |
| Model | `2312DRA50G` |
| SoC | Qualcomm Snapdragon 7s Gen 2 (`SM7435` / `SM7435-AB`) |
| ROM region | Global ROM |
| Software build | HyperOS `3.0.304.0.WNRMIXM` |
| Android version | Android 16 |
| Bootloader | Locked |
| Root state | Temporary root has been available/used; no persistent root/unlocked bootloader should be assumed |
| Analog output | Built-in 3.5 mm headphone jack |

Do not assume the temporary-root session remains active after reboot, or that a root shell is available in every terminal. The exact exploit/session activation steps were not captured in the artifacts summarized here.

### Bootloader constraint

The bootloader is locked. The troubleshooting plan does **not** depend on unlocking it or flashing a boot image. Temporary root can provide elevated privileges during the current running Android session, but it does not by itself unlock the bootloader or authorize flashing unsigned images. Avoid bootloader, EDL, downgrade, or partition-flashing approaches for this audio-policy experiment.

## 3. Reported audio symptoms and previous changes

### Main symptom

- Poweramp and Neutron were reported to show/behave as though the wired analog output remains at **48 kHz / 24-bit**, even while playing a **192 kHz / 24-bit FLAC**.
- The user does not have an external DAC in this signal path.

### MiSound / DSP observations

- The Xiaomi MiSound package was removed/disabled using ADB/Shizuku as part of prior troubleshooting. The exact package command and package identifier are not preserved in the available context.
- After that change, an Aurora diagnostic reportedly showed an active **Custom Aurora DSP** path.
- The diagnostic values described by the user were:
  - Source: 192 kHz / 24-bit.
  - Decoder/output data at the app/DSP layer: 192 kHz / 32-bit float (`float32`).
  - Android output path shown as float32.
- These values show that the source and an upstream processing stage can retain 192 kHz data. They do **not**, by themselves, prove that AudioFlinger, the audio HAL, Qualcomm codec, and analog output are actually running at 192 kHz.

Do not assume MiSound removal caused the 48 kHz limit, nor that Aurora’s float32 display means the physical DAC is operating at 192 kHz. Those are separate layers and require independent verification.

## 4. Working technical hypothesis

The saved scripts were designed around this hypothesis:

1. Android’s audio policy describes output mix ports and the sample rates each port advertises.
2. The normal shared-output `MIXER` profiles in the phone’s active audio policy XML appeared, in the saved analysis that informed the script, to be fixed at `48000`.
3. For an ordinary shared/mixed playback path, Android may choose a rate supported by the selected mixer profile. If that profile only advertises 48 kHz, the framework can mix/resample 192 kHz content down to 48 kHz before it reaches the HAL.
4. A temporary runtime-only overlay can test whether advertising `48000,96000,192000` for the relevant mix ports allows the actual wired-headset `MIXER` output thread to run at 192 kHz.

The policy file path targeted by the scripts is:

```text
/vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml
```

The three targeted `mixPort` entries are:

- `primary output`
- `raw`
- `deep_buffer`

The scripts change only the `samplingRates` attribute from exactly `samplingRates="48000"` to:

```xml
samplingRates="48000,96000,192000"
```

### Important limits of the hypothesis

- This is an experiment, not a guaranteed fix.
- Advertising a sample rate in policy does not prove that the Qualcomm audio HAL, driver, codec route, or analog output supports it.
- The wired-headset route must actually be active during verification.
- App-specific exclusive/direct output modes may use a different thread and can make the experiment’s result hard to interpret. The script’s explicit success criterion is a **wired-headset `MIXER` thread at 192000 Hz**.
- The `raw` and `deep_buffer` profiles are modified as part of the saved script design, but the result must be evaluated using the actual output thread and device shown in AudioFlinger.

## 5. Saved scripts and their roles

The companion ZIP includes these exact files:

### A. `garnet_audio_diag.sh` — read-only baseline diagnostics

Purpose: collect a baseline while a 192 kHz FLAC is actively playing through the 3.5 mm jack.

It requires root and creates a timestamped directory under:

```text
/sdcard/AudioDiag_YYYYMMDD_HHMMSS/
```

It collects:

- Device/build properties, Android version, vendor fingerprint, boot slot, verified-boot state, and lock-state properties.
- Relevant audio/Dolby/MiSound/vendor properties.
- `dumpsys media.audio_flinger`.
- `dumpsys media.audio_policy`.
- `dumpsys audio`.
- Installed and known/uninstalled audio-related packages, including MiSound/Dolby/Poweramp/Neutron matches.
- Audio policy XML, mixer paths, audio effects, platform-info and related configuration files from `/vendor`, `/odm`, `/system`, `/system_ext`, and `/product` where readable.
- SHA-256 hashes of copied configuration files.

The script states that it does **not** modify system files.

### B. `garnet_hires_mixer_temp_root.sh` — earlier v1 experiment

Purpose: temporary bind-mount overlay of the edited audio policy XML.

It:

- Uses the target policy XML path shown above.
- Backs up the original XML under `/data/local/tmp/garnet_hires_mixer/`.
- Extends the `samplingRates` list for `primary output`, `raw`, and `deep_buffer`.
- Bind-mounts the patched copy over the active XML path.
- Restarts `audioserver`.
- Has `install`, `verify`, and `rollback` modes.
- Does not write the vendor partition; a reboot removes the runtime bind mount.

This is an earlier revision. Prefer the newer v2 script below for further work because it has stricter patch checks and safer file metadata handling.

### C. `garnet_hires_mixer_temp_root_v2.sh` — newer preferred experiment

This is the most complete saved revision. Its default work directory is:

```text
/data/local/tmp/garnet_hires_mixer_v2/
```

Modes:

| Mode | Purpose | Effect |
|---|---|---|
| `inspect` | Print current target mix-port entries and wired-headset device-port information | Read-only |
| `prepare` | Back up the original XML and produce the patched XML | Writes only under `/data/local/tmp`; does not mount or restart audio |
| `install` | Prepare, bind-mount the overlay, restart audioserver, collect dumps | Active runtime change for this boot/session |
| `verify` | Collect fresh AudioFlinger/AudioPolicy dumps and assess the active wired-headset MIXER rate | Read-only collection |
| `rollback` | Unmount overlay and restart audioserver | Restores original active policy |

The script requires UID 0. It also checks the mount namespace. If the root shell is not in PID 1’s mount namespace, it tries to enter that namespace with `nsenter`; if that is necessary but `nsenter` is unavailable, the script fails closed instead of silently installing an overlay the audio server cannot see.

Before producing the patch, v2:

- Refuses to proceed if the config path is already mounted; it asks for rollback first.
- Saves a pristine backup of the currently visible vendor XML.
- Requires exactly one exact `samplingRates="48000"` attribute in each of the three named mix ports. If the expected profile structure differs, it aborts rather than guessing.
- Copies the vendor XML file’s owner, group, permissions, and SELinux label to the temporary patched file.
- Verifies that all three intended profiles contain the new list.
- Does not overwrite the vendor partition.

During `install`, it bind-mounts the patched temporary file at the active config path, verifies that the mounted config shows the updated rate list, restarts `audioserver`, and collects dumps.

### Exact success criterion in v2

The script parses `dumpsys media.audio_flinger` and looks for an output thread that satisfies all of these conditions:

- Thread type is `MIXER` (`type 0 (MIXER)`).
- Output device includes `AUDIO_DEVICE_OUT_WIRED_HEADSET`.
- The thread sample rate is `192000`.

Expected outcomes:

- `PASS`: a wired-headset MIXER thread is shown at 192000 Hz.
- `NOT PASS`: a wired-headset MIXER thread exists but is not shown at 192000 Hz.
- `INCONCLUSIVE`: no wired-headset MIXER route appears in the dump. In that case the user should insert the 3.5 mm plug, play audio, and run `verify` again.

The script explicitly says that “install completed” is **not** equivalent to a successful fix. Success requires `verify` to report `PASS`.

### Reversibility

- `rollback` unmounts the runtime overlay and restarts `audioserver`.
- Rebooting also removes the bind mount because the script does not make the overlay persistent.
- The backup and generated XML files under `/data/local/tmp/` may remain, but the active vendor policy file itself is not overwritten.

Do not confuse “temporary runtime mount” with a persistent firmware modification. Do not delete the backup before determining whether it is needed for review.

## 6. Windows PowerShell / ADB context

The user’s Windows ADB executable path was set as:

```powershell
$adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
& $adb devices
```

The observed device list included one physical device in `device` state and an Android emulator in `offline` state. The user asked whether `& $adb -d` would select the physical phone. Yes: `-d` selects the USB-attached Android device (when ADB can identify a single USB device); use it as part of a complete command, such as `& $adb -d shell` or `& $adb -d push ...`. If multiple USB devices are attached, use `-s <serial>` instead.

Example file transfer commands from the PC (assuming the scripts are in the current PowerShell directory):

```powershell
& $adb -d push .\garnet_audio_diag.sh /data/local/tmp/
& $adb -d push .\garnet_hires_mixer_temp_root_v2.sh /data/local/tmp/
& $adb -d shell chmod 755 /data/local/tmp/garnet_audio_diag.sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh
```

Example mode invocations (requires the phone’s temporary-root mechanism to provide a working `su -c`):

```powershell
& $adb -d shell su -c "sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh inspect"
& $adb -d shell su -c "sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh prepare"
& $adb -d shell su -c "sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh install"
& $adb -d shell su -c "sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh verify"
& $adb -d shell su -c "sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh rollback"
```

Always pass an explicit mode. In v2, if the mode argument is omitted, the script defaults to `install`.

If `su -c` is not compatible with the user’s temporary-root environment, open the root shell through that environment and run the script from the root shell. The script itself checks `id -u` and exits unless it is running as UID 0.

## 7. Recommended controlled troubleshooting sequence

This sequence is based on the saved scripts and their stated design. It is not evidence that these steps have already been completed.

### Phase 1 — establish a baseline before changing policy

1. Confirm the correct physical phone is selected by ADB (`adb devices`; use `-d` or a serial selector).
2. Ensure temporary root is active and verify that the shell is root (`id -u` should return `0`).
3. Insert the wired headphones into the 3.5 mm jack.
4. Play a known 24-bit / 192 kHz FLAC through an ordinary shared/mixed playback path.
5. Run `garnet_audio_diag.sh` while playback is active.
6. Preserve the entire `AudioDiag_*` directory and inspect the AudioFlinger/AudioPolicy dumps and active policy XML.

### Phase 2 — inspect and prepare the reversible overlay

1. Run v2 `inspect` and check what the three profile entries and Wired Headset device port actually look like on this specific firmware.
2. Run v2 `prepare` only. Review the printed diff. The intended change should be limited to the exact three sampling-rate attributes.
3. If the script refuses because the XML layout differs, stop. Do not weaken the guards or perform a broad search-and-replace without examining the actual XML.

### Phase 3 — install and verify

1. Only after reviewing the prepared patch, run v2 `install`.
2. Keep the 3.5 mm headphones plugged in and start a normal 192 kHz FLAC in an ordinary shared/mixed playback mode.
3. Run v2 `verify` during playback.
4. Interpret the result using the exact PASS / NOT PASS / INCONCLUSIVE rules above.
5. Save `audio_flinger_after.txt` and `audio_policy_after.txt` from the script work directory, along with the full console output.

### Phase 4 — rollback or continue diagnosis

- If the output is `PASS`, record the exact build, app, route, and dumps. Do not assume every app or output mode uses the same path.
- If `NOT PASS`, rollback and inspect the route/port/profile details before proposing any additional change. The HAL or device route may still constrain the rate.
- If `INCONCLUSIVE`, confirm that the jack is inserted, playback is active, and that AudioFlinger shows the wired route; then re-run `verify`.
- To restore the original runtime policy, run `rollback`. Rebooting also drops the bind mount.

## 8. What is known vs. still unknown

### Known/reported

- The target is a Redmi Note 13 Pro 5G (`garnet`, model `2312DRA50G`) with a Global HyperOS 3.0.304.0.WNRMIXM / Android 16 build.
- Bootloader is locked; temporary root has been used/available.
- The issue concerns the built-in 3.5 mm wired output, not USB DAC output.
- The source is a 24-bit / 192 kHz FLAC, while Poweramp/Neutron have been reported to show or behave as though the output remains 48 kHz / 24-bit.
- MiSound was removed via ADB/Shizuku during prior troubleshooting.
- An Aurora diagnostic reportedly showed source 192 kHz / 24-bit and float32 processing/output at an upstream stage.
- A read-only diagnostic script, an earlier v1 overlay script, and a more complete v2 overlay script have been saved.

### Not confirmed in the retrievable context

- Whether `garnet_audio_diag.sh` has been run on the phone and what its complete output was.
- Whether v2 `inspect` or `prepare` was run on the device.
- Whether v2 `install` was executed.
- Whether v2 `verify` ever returned `PASS`.
- Whether the active wired-headset MIXER thread was previously observed at 48 kHz or 192 kHz in a complete AudioFlinger dump.
- The exact installed package name/state after MiSound removal.
- The exact temporary-root mechanism, activation steps, expiry behavior, and whether `nsenter` is available on the current session.
- Whether Poweramp/Neutron were using Android shared mixer, direct, or exclusive output in each earlier test.
- Whether any issue remains after a reboot or after re-granting temporary root.

Do not invent these missing results. Ask the user for current command output or diagnostic files when a new decision depends on them.

## 9. Related hardware research (background only)

A saved comparison note describes the Redmi’s Snapdragon 7s Gen 2 as having Qualcomm Aqstic audio capability with a theoretical 24-bit / 192 kHz playback ceiling, and notes Xiaomi’s 3.5 mm jack. This supports the idea that the hardware class is capable of high-resolution playback, but it does not prove the exact analog implementation or active driver path on this firmware.

The note also compares the phone’s headphone output with a laptop headphone out using a Realtek ALC3251 codec. That comparison is peripheral to the current problem. It found no direct lab measurements for either exact device’s headphone jack, so do not treat theoretical codec figures as actual output measurements.

## 10. Notes for the next AI assistant

- Start with the exact current state and available logs; do not assume the v2 script was already installed.
- Prefer the v2 script over v1 for the next controlled experiment.
- Preserve the original baseline dumps before changing anything.
- Keep the experiment reversible and runtime-only; do not suggest flashing vendor images or unlocking the bootloader for this test.
- Distinguish the following sample rates clearly: source file rate, decoder/DSP rate, AudioTrack/client rate, AudioFlinger MIXER thread rate, HAL stream rate, and the actual hardware codec/analog path. A 192 kHz value at one layer does not prove 192 kHz at every downstream layer.
- The decisive test selected by the saved script is an active `AUDIO_DEVICE_OUT_WIRED_HEADSET` **MIXER** thread at `192000` Hz.
- If the result is not PASS, first inspect the actual firmware XML and AudioFlinger/AudioPolicy dumps. Do not broaden the patch to unrelated files (`mixer_paths.xml`, `audio_effects.xml`, libraries, etc.) without new evidence.
- The user prefers a clear step-by-step explanation and commands that work from Windows PowerShell where relevant.

---

## 11. Companion files

The ZIP accompanying this Markdown contains:

```text
scripts/
  garnet_audio_diag.sh                 # read-only diagnostic collector
  garnet_hires_mixer_temp_root.sh       # earlier v1 overlay script
  garnet_hires_mixer_temp_root_v2.sh    # newer, preferred overlay script
```

SHA-256 hashes of the packaged scripts:

```text
 ec2c711284def3a7f7e6e8a5ecc83bc5f971299e105ea04d02326a51640cf787  garnet_audio_diag.sh
 0415cb31f50c34fb57028ff020d01831ea3b025383290690d234ec640416264b  garnet_hires_mixer_temp_root.sh
 7c953281a1006a7faf267ef4da5f450192e42b213583ff266876431fe774a0e7  garnet_hires_mixer_temp_root_v2.sh
```

**End of handoff.**

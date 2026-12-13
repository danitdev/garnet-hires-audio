#!/system/bin/sh
# Reversible temporary shared-mixer-rate experiment for Redmi Note 13 Pro 5G (garnet).
#
# v3 extends these audio-policy profiles:
#   mixPort: primary output -> samplingRates 48/96/192 kHz
#   mixPort: raw            -> samplingRates 48/96/192 kHz
#   mixPort: deep_buffer    -> samplingRates 48/96/192 kHz
#   devicePort: Wired Headset gets an additional PCM_24_BIT_PACKED profile
#               at 48/96/192 kHz; its original PCM_16_BIT/48 kHz fallback stays.
#
# The added devicePort format matches the primary mixer mixPort format and is
# already listed in the existing direct_pcm profile for the wired-headset route.
# It does not modify mixer_paths, audio_effects, vendor libraries, boot images, or the
# vendor partition. The patched XML is bind-mounted at runtime; reboot removes
# that runtime mount. The script never kills audioserver directly. This is an experiment, not a guarantee that the Qualcomm
# HAL will accept a 192 kHz shared MIXER stream.
#
# Usage (run from an adb root shell / su -c):
#   sh /data/local/tmp/garnet_hires_mixer_temp_root_v3_1.sh inspect
#   sh /data/local/tmp/garnet_hires_mixer_temp_root_v3_1.sh prepare
#   sh /data/local/tmp/garnet_hires_mixer_temp_root_v3_1.sh install
#   sh /data/local/tmp/garnet_hires_mixer_temp_root_v3_1.sh verify
#   sh /data/local/tmp/garnet_hires_mixer_temp_root_v3_1.sh rollback
#
# IMPORTANT: default mode is inspect (read-only), never install.
# v3.1: parse multi-line XML profiles correctly; never SIGTERM audioserver.

CONFIG="${GARNET_CONFIG:-/vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml}"
WORKDIR="${GARNET_WORKDIR:-/data/local/tmp/garnet_hires_mixer_v3}"
ORIGINAL="$WORKDIR/audio_policy_configuration.original.xml"
PATCHED="$WORKDIR/audio_policy_configuration.hires.xml"
TMP_PATCH="$WORKDIR/audio_policy_configuration.hires.tmp.xml"
DUMP_AF="$WORKDIR/audio_flinger_after.txt"
DUMP_AP="$WORKDIR/audio_policy_after.txt"
MARKER="$WORKDIR/overlay_active"
RATE_LIST="48000,96000,192000"

log() { echo "[garnet-hires-v3.1] $*"; }
die() { log "ERROR: $*"; exit 1; }

[ "$(id -u 2>/dev/null)" = "0" ] || die "Root required. Run through su -c."

MODE="${1:-inspect}"
case "$MODE" in
    inspect|prepare|install|verify|rollback) ;;
    *) echo "Usage: sh $0 [inspect|prepare|install|verify|rollback]"; exit 2 ;;
esac

# Mount changes must be visible to init/audioserver. If su uses a private mount
# namespace, re-execute in PID 1's namespace or fail without making changes.
SELF_NS="$(readlink /proc/self/ns/mnt 2>/dev/null)"
INIT_NS="$(readlink /proc/1/ns/mnt 2>/dev/null)"
if { [ "$MODE" = "install" ] || [ "$MODE" = "rollback" ]; } && [ -n "$SELF_NS" ] && [ -n "$INIT_NS" ] && [ "$SELF_NS" != "$INIT_NS" ]; then
    if command -v nsenter >/dev/null 2>&1; then
        log "Entering PID 1 mount namespace..."
        exec nsenter -t 1 -m /system/bin/sh "$0" "$MODE"
    fi
    die "Root shell has a private mount namespace and nsenter is unavailable. No changes made."
fi

is_mounted() {
    awk -v p="$CONFIG" '$2 == p { found=1 } END { exit(found ? 0 : 1) }' /proc/mounts
}

show_target_profiles() {
    [ -r "$CONFIG" ] || die "Cannot read $CONFIG"
    log "Current target audio-policy XML profiles (read-only):"
    awk '
      /<mixPort[^>]*name="primary output"/ { mix="primary output" }
      /<mixPort[^>]*name="raw"/             { mix="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { mix="deep_buffer" }
      { if (mix != "") print "  " $0 }
      /<\/mixPort>/ { if (mix != "") print "  ---"; mix="" }
      /<devicePort[^>]*tagName="Wired Headset"/ {
          wired=1
          print "  [Wired Headset devicePort]"
          print "  " $0
          next
      }
      wired { print "  " $0 }
      /<\/devicePort>/ { if (wired) print "  ---"; wired=0 }
    ' "$CONFIG"
}

# Validate the three mixPort sampling-rate lists and a matching PCM24
# Wired Headset devicePort profile. The original PCM16/48 profile is retained
# as a compatibility fallback. This is a structural check, not a HAL test.
validate_target_rates() {
    FILE="$1"
    awk -v rates="$RATE_LIST" '
      function finish_profile() {
          if (profile_text ~ /format="AUDIO_FORMAT_PCM_16_BIT"/ && profile_text ~ /samplingRates="48000"/) fallback++
          if (profile_text ~ /format="AUDIO_FORMAT_PCM_24_BIT_PACKED"/) {
              hires_profiles++
              if (index(profile_text, "samplingRates=\"" rates "\"") > 0) hires_valid++
              else hires_bad++
          }
          profile_text=""
          in_profile=0
      }
      function check(k) {
          if (profiles[k] != 1 || valid[k] != 1 || bad[k] != 0) {
              printf "invalid %s mixPort profile: lines=%d expected-rate-lines=%d unexpected=%d\n", k, profiles[k], valid[k], bad[k] > "/dev/stderr"
              failed=1
          }
      }
      /<mixPort[^>]*name="primary output"/ { mix="primary" }
      /<mixPort[^>]*name="raw"/             { mix="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { mix="deep" }
      /<devicePort[^>]*tagName="Wired Headset"/ { wired=1; device_blocks++ }
      mix != "" && /samplingRates="/ {
          profiles[mix]++
          if (index($0, "samplingRates=\"" rates "\"") > 0) valid[mix]++
          else bad[mix]++
      }
      wired && !in_profile && /<profile([[:space:]]|>)/ {
          in_profile=1
          profile_text=$0
          if ($0 ~ /\/>/) finish_profile()
      }
      wired && in_profile && !/<profile([[:space:]]|>)/ {
          profile_text=profile_text " " $0
          if ($0 ~ /\/>/) finish_profile()
      }
      /<\/mixPort>/ { mix="" }
      wired && /<\/devicePort>/ { if (in_profile) finish_profile(); device_closes++; wired=0 }
      END {
          check("primary"); check("raw"); check("deep")
          if (device_blocks != 1 || device_closes != 1 || fallback < 1 || hires_profiles != 1 || hires_valid != 1 || hires_bad != 0) {
              printf "invalid Wired Headset devicePort: blocks=%d closes=%d PCM16-48-fallbacks=%d PCM24-profiles=%d PCM24-valid=%d PCM24-invalid=%d\n", device_blocks, device_closes, fallback, hires_profiles, hires_valid, hires_bad > "/dev/stderr"
              failed=1
          }
          if (failed) exit 1
          print "Three mixPorts and the PCM24 Wired Headset profile advertise " rates "; PCM16/48000 fallback retained"
      }
    ' "$FILE"
}

prepare_patch() {
    [ -f "$CONFIG" ] || die "Expected config not found: $CONFIG"
    [ -r "$CONFIG" ] || die "Cannot read $CONFIG"
    mkdir -p "$WORKDIR" || die "Cannot create $WORKDIR"

    if is_mounted; then
        die "The config path is already mounted. Run rollback first, then prepare/install."
    fi

    # Keep a pristine copy of the exact source XML used for this patch.
    if [ ! -f "$ORIGINAL" ] || ! cmp -s "$CONFIG" "$ORIGINAL"; then
        cp -p "$CONFIG" "$ORIGINAL" || die "Could not back up original XML"
        log "Backed up original XML: $ORIGINAL"
    else
        log "Using existing matching original backup: $ORIGINAL"
    fi

    rm -f "$TMP_PATCH"
    awk -v rates="$RATE_LIST" '
      function finish_profile() {
          if (profile_text ~ /format="AUDIO_FORMAT_PCM_16_BIT"/ && profile_text ~ /samplingRates="48000"/) fallback++
          if (profile_text ~ /format="AUDIO_FORMAT_PCM_24_BIT_PACKED"/) {
              hires_profiles++
              if (index(profile_text, "samplingRates=\"" rates "\"") > 0) hires_valid++
              else hires_bad++
          }
          profile_text=""
          in_profile=0
      }
      /<mixPort[^>]*name="primary output"/ { mix="primary" }
      /<mixPort[^>]*name="raw"/             { mix="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { mix="deep" }
      /<devicePort[^>]*tagName="Wired Headset"/ { wired=1; device_blocks++ }

      mix != "" && /samplingRates="/ {
          profiles[mix]++
          if (sub(/samplingRates="48000"/, "samplingRates=\"" rates "\"")) changed[mix]++
          else if (index($0, "samplingRates=\"" rates "\"") > 0) already[mix]++
          else bad[mix]++
      }
      wired && !in_profile && /<profile([[:space:]]|>)/ {
          in_profile=1
          profile_text=$0
          if ($0 ~ /\/>/) finish_profile()
      }
      wired && in_profile && !/<profile([[:space:]]|>)/ {
          profile_text=profile_text " " $0
          if ($0 ~ /\/>/) finish_profile()
      }

      wired && /<\/devicePort>/ {
          device_closes++
          if (in_profile) finish_profile()
          if (hires_profiles == 0) {
              print "        <profile name=\"\" format=\"AUDIO_FORMAT_PCM_24_BIT_PACKED\" samplingRates=\"" rates "\" channelMasks=\"AUDIO_CHANNEL_OUT_STEREO\"/>"
              hires_profiles++
              hires_valid++
              inserted++
          }
          wired=0
      }
      { print }
      /<\/mixPort>/ { mix="" }

      END {
          keys[1]="primary"; keys[2]="raw"; keys[3]="deep"
          for (i=1; i<=3; i++) {
              k=keys[i]
              if (profiles[k] != 1 || changed[k] + already[k] != 1 || bad[k] != 0) {
                  printf "Expected exactly one 48000-only (or already patched) samplingRates profile for %s; profiles=%d changed=%d already=%d unexpected=%d\n", k, profiles[k], changed[k], already[k], bad[k] > "/dev/stderr"
                  failed=1
              }
          }
          if (device_blocks != 1 || device_closes != 1 || fallback < 1 || hires_profiles != 1 || hires_valid != 1 || hires_bad != 0) {
              printf "Expected one Wired Headset devicePort, its PCM16/48000 fallback, and one PCM24/%s profile; blocks=%d closes=%d fallback=%d PCM24=%d valid=%d invalid=%d\n", rates, device_blocks, device_closes, fallback, hires_profiles, hires_valid, hires_bad > "/dev/stderr"
              failed=1
          }
          if (failed) exit 20
      }
    ' "$ORIGINAL" > "$TMP_PATCH" || {
        rm -f "$TMP_PATCH"
        die "Could not safely patch all four profiles; nothing mounted."
    }

    [ -s "$TMP_PATCH" ] || die "Patched XML is empty"

    # Preserve source metadata and SELinux label on the bind-mount source.
    META="$(stat -c '%a %u %g' "$CONFIG" 2>/dev/null)" || die "stat cannot read config metadata"
    set -- $META
    [ "$#" -eq 3 ] || die "Could not parse config file mode/owner/group"
    FILE_MODE="$1"; FILE_UID="$2"; FILE_GID="$3"
    chown "$FILE_UID:$FILE_GID" "$TMP_PATCH" || die "Could not preserve XML owner/group"
    chmod "$FILE_MODE" "$TMP_PATCH" || die "Could not preserve XML mode"

    SELINUX_STATE="$(getenforce 2>/dev/null)"
    FILE_CONTEXT="$(ls -Zd "$CONFIG" 2>/dev/null | awk 'NR == 1 {print $1}')"
    if [ -n "$FILE_CONTEXT" ] && [ "$FILE_CONTEXT" != "?" ]; then
        command -v chcon >/dev/null 2>&1 || die "chcon is unavailable; cannot preserve SELinux label safely"
        chcon "$FILE_CONTEXT" "$TMP_PATCH" || die "Could not preserve config SELinux label ($FILE_CONTEXT)"
    elif [ "$SELINUX_STATE" = "Enforcing" ]; then
        die "SELinux is enforcing but the original file label could not be read; refusing overlay"
    fi

    mv "$TMP_PATCH" "$PATCHED" || die "Could not finalize patched XML"
    validate_target_rates "$PATCHED" || die "Patched XML validation failed; nothing mounted."

    # Use an XML parser if one exists on this ROM; do not require one.
    if command -v xmllint >/dev/null 2>&1; then
        xmllint --noout "$PATCHED" || die "xmllint rejected patched XML; nothing mounted."
    fi

    log "Prepared XML: $PATCHED"
    log "Updated mixPort rates: primary output, raw, deep_buffer -> $RATE_LIST"
    log "Added a matching Wired Headset PCM_24_BIT_PACKED profile at $RATE_LIST."
    log "The original Wired Headset PCM_16_BIT/48000 profile is preserved as fallback."
    log "Original file metadata: mode=$FILE_MODE uid=$FILE_UID gid=$FILE_GID SELinux=${FILE_CONTEXT:-unavailable} state=${SELINUX_STATE:-unknown}"
    log "No vendor partition file was overwritten."
    if command -v diff >/dev/null 2>&1; then
        log "Patch diff (review this before install):"
        diff -u "$ORIGINAL" "$PATCHED" 2>/dev/null
    fi
}

restart_audio() {
    old_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
    command -v setprop >/dev/null 2>&1 || return 1
    setprop ctl.restart audioserver 2>/dev/null || return 1
    i=0
    while [ "$i" -lt 20 ]; do
        new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
        if [ -n "$new_pid" ] && { [ -z "$old_pid" ] || [ "$new_pid" != "$old_pid" ]; }; then
            log "audioserver restarted: ${old_pid:-not-running} -> $new_pid"
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done
    log "Could not confirm an audioserver PID change; refusing to signal the process directly."
    return 1
}

collect_dumps() {
    mkdir -p "$WORKDIR" || die "Cannot create $WORKDIR"
    dumpsys media.audio_flinger > "$DUMP_AF" 2>&1 || die "dumpsys media.audio_flinger failed"
    dumpsys media.audio_policy > "$DUMP_AP" 2>&1 || die "dumpsys media.audio_policy failed"
    log "Saved: $DUMP_AF"
    log "Saved: $DUMP_AP"

    echo
    log "MIXER output threads (rate + actual routed device + HAL flags):"
    awk '
      function emit() {
        if (have && mixer) {
          print header
          print "  " rate
          print "  " devices
          print "  " halflags
          if (devices ~ /AUDIO_DEVICE_OUT_WIRED_HEADSET/ && rate ~ /192000/) headset192=1
          if (devices ~ /AUDIO_DEVICE_OUT_WIRED_HEADSET/) headset_seen=1
        }
      }
      /^Output thread / {
        emit(); have=1; header=$0
        mixer=($0 ~ /type 0 \(MIXER\)/)
        rate="(sample rate not shown)"; devices="(output device not shown)"; halflags="(HAL flags not shown)"
        next
      }
      have && mixer && /Sample rate:/ { rate=$0; next }
      have && mixer && /Output devices:/ { devices=$0; next }
      have && mixer && /AudioStreamOut:/ { halflags=$0; next }
      END {
        emit()
        if (headset192) print "RESULT: PASS — wired-headset MIXER is running at 192000 Hz."
        else if (headset_seen) print "RESULT: NOT PASS — wired-headset MIXER exists, but it is not shown at 192000 Hz."
        else print "RESULT: INCONCLUSIVE — no wired-headset MIXER route appears. Insert the 3.5 mm plug, play audio, then run verify again."
      }
    ' "$DUMP_AF"

    echo
    log "Audio policy profile excerpts:"
    awk '
      /"primary output"|"raw"|"deep_buffer"|"Wired Headset"/ { left=10; print; next }
      left > 0 { print; left-- }
    ' "$DUMP_AP"
    echo
    log "Loaded policy source:"
    grep 'Config source:' "$DUMP_AP" 2>/dev/null
}

rollback() {
    changed=0
    if is_mounted; then
        log "Unmounting temporary audio-policy overlay..."
        umount "$CONFIG" || die "Unmount failed. Reboot to remove the runtime bind mount."
        changed=1
    else
        log "No bind mount exists at $CONFIG."
    fi
    rm -f "$MARKER"
    if [ "$changed" = "1" ]; then
        restart_audio || die "Overlay removed, but audioserver restart was not confirmed; reboot to reload the original policy."
    fi
    log "Rollback complete; original vendor policy is active."
}

case "$MODE" in
    inspect)
        show_target_profiles
        ;;
    prepare)
        prepare_patch
        log "PREPARE ONLY: no mount, no service restart, no active audio changes."
        ;;
    install)
        prepare_patch
        mount -o bind "$PATCHED" "$CONFIG" || die "Bind mount failed; no vendor file was written."
        touch "$MARKER" || { umount "$CONFIG" 2>/dev/null; die "Could not write overlay marker; overlay removed."; }
        if ! validate_target_rates "$CONFIG"; then
            umount "$CONFIG" 2>/dev/null; rm -f "$MARKER"
            die "Mounted config validation failed; overlay removed."
        fi
        log "Overlay visible at active config path. Restarting audioserver..."
        if ! restart_audio; then
            log "Service restart failed; removing overlay and restoring original policy..."
            umount "$CONFIG" 2>/dev/null; rm -f "$MARKER"
            restart_audio || log "Could not restart after rollback; reboot the phone."
            die "AudioServer restart failed; overlay removed."
        fi
        sleep 2
        collect_dumps
        echo
        log "Install is NOT a success unless verify reports PASS for the wired-headset MIXER."
        log "Connect the 3.5 mm headphones, play a normal 192 kHz file, then run: su -c 'sh $0 verify'"
        log "Rollback: su -c 'sh $0 rollback' (reboot also removes the runtime overlay)."
        ;;
    verify)
        collect_dumps
        ;;
    rollback)
        rollback
        ;;
esac

#!/system/bin/sh
# Reversible temporary shared-mixer-rate experiment for Redmi Note 13 Pro 5G (garnet).
#
# It changes only the samplingRates list of these primary-HAL mixer ports:
#   primary output, raw, deep_buffer
# It does NOT touch devicePorts, mixer_paths, audio_effects, vendor libraries,
# boot images, or the vendor partition. The patched XML is bind-mounted at runtime.
# A reboot removes the bind mount.
#
# Usage:
#   su -c 'sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh inspect'
#   su -c 'sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh prepare'
#   su -c 'sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh install'
#   su -c 'sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh verify'
#   su -c 'sh /data/local/tmp/garnet_hires_mixer_temp_root_v2.sh rollback'

CONFIG="${GARNET_CONFIG:-/vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml}"
WORKDIR="${GARNET_WORKDIR:-/data/local/tmp/garnet_hires_mixer_v2}"
ORIGINAL="$WORKDIR/audio_policy_configuration.original.xml"
PATCHED="$WORKDIR/audio_policy_configuration.hires.xml"
TMP_PATCH="$WORKDIR/audio_policy_configuration.hires.tmp.xml"
DUMP_AF="$WORKDIR/audio_flinger_after.txt"
DUMP_AP="$WORKDIR/audio_policy_after.txt"
MARKER="$WORKDIR/overlay_active"
RATE_LIST="48000,96000,192000"

log() { echo "[garnet-hires-v2] $*"; }
die() { log "ERROR: $*"; exit 1; }

[ "$(id -u 2>/dev/null)" = "0" ] || die "Root required. Run through su -c."

# All mount operations must be visible to init/audioserver. Fail closed if we
# cannot enter PID 1's mount namespace.
SELF_NS="$(readlink /proc/self/ns/mnt 2>/dev/null)"
INIT_NS="$(readlink /proc/1/ns/mnt 2>/dev/null)"
MODE="${1:-install}"
if [ -n "$SELF_NS" ] && [ -n "$INIT_NS" ] && [ "$SELF_NS" != "$INIT_NS" ]; then
    if command -v nsenter >/dev/null 2>&1; then
        log "Entering PID 1 mount namespace..."
        exec nsenter -t 1 -m /system/bin/sh "$0" "$MODE"
    fi
    die "Root shell has a private mount namespace and nsenter is unavailable. No changes made."
fi

is_mounted() {
    awk -v p="$CONFIG" '$2 == p { found=1 } END { exit(found ? 0 : 1) }' /proc/mounts
}

restart_audio() {
    old_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
    setprop ctl.restart audioserver 2>/dev/null
    i=0
    while [ "$i" -lt 12 ]; do
        new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
        if [ -n "$new_pid" ] && { [ -z "$old_pid" ] || [ "$new_pid" != "$old_pid" ]; }; then
            log "audioserver restarted: ${old_pid:-not-running} -> $new_pid"
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done

    # Fallback for environments where ctl.restart is unavailable to this root.
    if [ -n "$old_pid" ]; then
        log "Service-control restart did not replace PID; sending SIGTERM to audioserver..."
        kill -TERM "$old_pid" 2>/dev/null
    else
        setprop ctl.start audioserver 2>/dev/null
    fi
    i=0
    while [ "$i" -lt 12 ]; do
        new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
        if [ -n "$new_pid" ] && { [ -z "$old_pid" ] || [ "$new_pid" != "$old_pid" ]; }; then
            log "audioserver is back: $new_pid"
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done
    return 1
}

show_target_profiles() {
    [ -r "$CONFIG" ] || die "Cannot read $CONFIG"
    log "Current target mixer-port XML entries (read-only):"
    awk '
      /<mixPort[^>]*name="primary output"/ { target="primary output" }
      /<mixPort[^>]*name="raw"/             { target="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { target="deep_buffer" }
      target != "" { print "  " $0 }
      /<\/mixPort>/ { if (target != "") print "  ---"; target="" }
      /<devicePort[^>]*tagName="Wired Headset"/ { wired=1; print "  [Wired Headset devicePort]"; print "  " $0; next }
      wired { print "  " $0 }
      /<\/devicePort>/ { if (wired) print "  ---"; wired=0 }
    ' "$CONFIG"
}

prepare_patch() {
    [ -f "$CONFIG" ] || die "Expected config not found: $CONFIG"
    [ -r "$CONFIG" ] || die "Cannot read $CONFIG"
    mkdir -p "$WORKDIR" || die "Cannot create $WORKDIR"

    if is_mounted; then
        die "The config path is already mounted. Run rollback first, then prepare/install."
    fi

    # Preserve a pristine backup of the currently active vendor XML.
    if [ ! -f "$ORIGINAL" ] || ! cmp -s "$CONFIG" "$ORIGINAL"; then
        cp -p "$CONFIG" "$ORIGINAL" || die "Could not back up original XML"
        log "Backed up original XML: $ORIGINAL"
    else
        log "Using existing matching original backup: $ORIGINAL"
    fi

    rm -f "$TMP_PATCH"
    awk -v rates="$RATE_LIST" '
      /<mixPort[^>]*name="primary output"/ { target="primary" }
      /<mixPort[^>]*name="raw"/             { target="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { target="deep" }
      target != "" && /samplingRates="/ {
          if (sub(/samplingRates="48000"/, "samplingRates=\"" rates "\"")) {
              changed[target]++
          }
      }
      { print }
      /<\/mixPort>/ { target="" }
      END {
          if (changed["primary"] != 1 || changed["raw"] != 1 || changed["deep"] != 1) {
              print "Expected exactly one 48000-only samplingRates attribute in each target mixPort; got primary=" changed["primary"] ", raw=" changed["raw"] ", deep_buffer=" changed["deep"] > "/dev/stderr"
              exit 20
          }
      }
    ' "$ORIGINAL" > "$TMP_PATCH" || {
        rm -f "$TMP_PATCH"
        die "Could not safely patch all three mixer profiles; nothing mounted."
    }

    # Copy the vendor XML's ownership, mode and SELinux label onto the overlay
    # source. Without this, audioserver may be denied access to a /data-labelled file.
    META="$(stat -c '%a %u %g' "$CONFIG" 2>/dev/null)" || die "stat cannot read config metadata"
    set -- $META
    [ "$#" -eq 3 ] || die "Could not parse config file mode/owner/group"
    FILE_MODE="$1"
    FILE_UID="$2"
    FILE_GID="$3"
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

    # Verify the exact three entries exist in the completed file.
    PATCH_COUNTS="$(awk '
      /<mixPort[^>]*name="primary output"/ { target="primary" }
      /<mixPort[^>]*name="raw"/             { target="raw" }
      /<mixPort[^>]*name="deep_buffer"/     { target="deep" }
      target != "" && /samplingRates="48000,96000,192000"/ { verified[target]++ }
      /<\/mixPort>/ { target="" }
      END {
        if (verified["primary"] == 1 && verified["raw"] == 1 && verified["deep"] == 1) print "3"
        else print "invalid"
      }
    ' "$PATCHED")"
    [ "$PATCH_COUNTS" = "3" ] || die "Could not verify the three target mixPort rate lists"
    [ -s "$PATCHED" ] || die "Patched XML is empty"

    log "Prepared XML: $PATCHED"
    log "Profile changes: primary output, raw, deep_buffer -> $RATE_LIST"
    log "Original file: mode=$FILE_MODE uid=$FILE_UID gid=$FILE_GID SELinux=${FILE_CONTEXT:-unavailable} state=${SELINUX_STATE:-unknown}"
    log "No vendor partition file was overwritten."
    if command -v diff >/dev/null 2>&1; then
        log "Patch diff (only intended profile lines should appear):"
        diff -u "$ORIGINAL" "$PATCHED" 2>/dev/null
    fi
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
        emit()
        have=1
        header=$0
        mixer=($0 ~ /type 0 \(MIXER\)/)
        rate="(sample rate not shown)"
        devices="(output device not shown)"
        halflags="(HAL flags not shown)"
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
    log "Audio policy profile excerpts after AudioServer restart:"
    awk '
      /"primary output"|"raw"|"deep_buffer"/ { left=10; print; next }
      left > 0 { print; left-- }
    ' "$DUMP_AP"
    echo
    log "Loaded policy source:"
    grep 'Config source:' "$DUMP_AP" 2>/dev/null
}

rollback() {
    if is_mounted; then
        log "Unmounting temporary audio-policy overlay..."
        umount "$CONFIG" || die "Unmount failed. Reboot to remove the runtime bind mount."
    else
        log "No bind mount exists at $CONFIG."
    fi
    rm -f "$MARKER"
    restart_audio || die "Could not restart audioserver after rollback; reboot the phone."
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
        if ! grep -q 'samplingRates="48000,96000,192000"' "$CONFIG"; then
            umount "$CONFIG" 2>/dev/null
            rm -f "$MARKER"
            die "Mounted config does not expose patched profiles; overlay removed."
        fi
        log "Overlay visible at active config path. Restarting audioserver..."
        if ! restart_audio; then
            log "Service restart failed; removing overlay and restoring original policy..."
            umount "$CONFIG" 2>/dev/null
            rm -f "$MARKER"
            restart_audio || log "Could not restart after rollback; reboot the phone."
            die "AudioServer restart failed; original policy overlay removed."
        fi
        sleep 2
        collect_dumps
        echo
        log "Install completed, but it is NOT considered successful until verify reports PASS for the wired-headset MIXER."
        log "Plug in the 3.5 mm headphones, play a normal 192 kHz file, then run: su -c 'sh $0 verify'"
        log "Rollback: su -c 'sh $0 rollback' (reboot also removes the overlay)."
        ;;
    verify)
        collect_dumps
        ;;
    rollback)
        rollback
        ;;
    *)
        echo "Usage: sh $0 [inspect|prepare|install|verify|rollback]"
        exit 2
        ;;
esac

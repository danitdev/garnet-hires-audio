#!/system/bin/sh
# Reversible, runtime-only shared-mixer sample-rate test for Redmi Note 13 Pro 5G (garnet).
# It changes only the primary output, raw, and deep_buffer MIXER profiles in the
# active Qualcomm audio policy XML, then bind-mounts the patched copy over it.
# No vendor/system partition is written. A reboot removes the bind mount.

CONFIG="/vendor/etc/audio/sku_parrot_qssi/audio_policy_configuration.xml"
WORKDIR="/data/local/tmp/garnet_hires_mixer"
ORIGINAL="$WORKDIR/audio_policy_configuration.original.xml"
PATCHED="$WORKDIR/audio_policy_configuration.hires.xml"
DUMP_AF="$WORKDIR/audio_flinger_after.txt"
DUMP_AP="$WORKDIR/audio_policy_after.txt"

log() { echo "[garnet-hires] $*"; }
die() { log "ERROR: $*"; exit 1; }

if [ "$(id -u 2>/dev/null)" != "0" ]; then
    die "Root required. Run with: su -c 'sh $0 install'"
fi

# Mount, rollback, and verification must run in the namespace shared with PID 1.
SELF_NS="$(readlink /proc/self/ns/mnt 2>/dev/null)"
INIT_NS="$(readlink /proc/1/ns/mnt 2>/dev/null)"
if [ -n "$SELF_NS" ] && [ -n "$INIT_NS" ] && [ "$SELF_NS" != "$INIT_NS" ]; then
    if command -v nsenter >/dev/null 2>&1; then
        log "Entering init mount namespace so audioserver sees the bind mount..."
        exec nsenter -t 1 -m /system/bin/sh "$0" "${1:-install}"
    else
        die "This su shell has a private mount namespace and nsenter is unavailable. No changes were made."
    fi
fi

restart_audio() {
    old_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
    setprop ctl.restart audioserver 2>/dev/null
    sleep 5
    new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"

    # Some temporary-root environments cannot issue ctl.restart. Try a normal
    # SIGTERM and let init restart the service.
    if [ -n "$old_pid" ] && [ "$new_pid" = "$old_pid" ]; then
        kill -TERM "$old_pid" 2>/dev/null
        sleep 5
        new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
    fi

    if [ -z "$new_pid" ]; then
        setprop ctl.start audioserver 2>/dev/null
        sleep 5
        new_pid="$(pidof audioserver 2>/dev/null | awk '{print $1}')"
    fi

    [ -n "$new_pid" ] || return 1
    log "audioserver PID: ${old_pid:-unknown} -> $new_pid"
    return 0
}

is_mounted() {
    awk -v p="$CONFIG" '$2 == p { found=1 } END { exit(found ? 0 : 1) }' /proc/mounts
}

rollback() {
    if is_mounted; then
        log "Removing temporary bind mount..."
        umount "$CONFIG" || die "Could not unmount $CONFIG. Reboot to remove the temporary mount."
    else
        log "No temporary bind mount found."
    fi
    restart_audio || die "Could not restart audioserver. Reboot the phone."
    log "Rollback complete. Original vendor XML is active again."
    log "A reboot also removes this runtime-only modification."
}

verify() {
    mkdir -p "$WORKDIR" || die "Cannot create $WORKDIR"
    dumpsys media.audio_flinger > "$DUMP_AF" 2>&1
    dumpsys media.audio_policy > "$DUMP_AP" 2>&1
    log "Saved current dumps:"
    log "  $DUMP_AF"
    log "  $DUMP_AP"
    echo
    log "MIXER output threads and their sample rates:"
    awk '
      /^Output thread / { in_mixer = ($0 ~ /type 0 \(MIXER\)/); header=$0 }
      in_mixer && /Sample rate:/ { print header; print "  " $0; in_mixer=0 }
    ' "$DUMP_AF"
    echo
    log "The target is 192000 Hz on the active MIXER thread(s), not merely on a DIRECT thread."
}

MODE="${1:-install}"
case "$MODE" in
    rollback)
        rollback
        exit 0
        ;;
    verify)
        verify
        exit 0
        ;;
    install)
        ;;
    *)
        echo "Usage: sh $0 [install|verify|rollback]"
        exit 2
        ;;
esac

[ -f "$CONFIG" ] || die "Expected config not found: $CONFIG"
[ -r "$CONFIG" ] || die "Cannot read $CONFIG"
mkdir -p "$WORKDIR" || die "Cannot create $WORKDIR"

# Remove a previous copy of this script's overlay before rebuilding it.
if is_mounted; then
    log "Removing previous temporary overlay before reinstalling..."
    umount "$CONFIG" || die "Could not remove previous bind mount"
fi

# Refresh baseline if the visible vendor config differs (e.g. after an OTA).
if [ ! -f "$ORIGINAL" ] || ! cmp -s "$CONFIG" "$ORIGINAL"; then
    cp -p "$CONFIG" "$ORIGINAL" || die "Could not back up original XML"
    log "Saved original XML to $ORIGINAL"
fi

# The framework's non-direct MIXER profiles choose the highest rate in their
# advertised profile (up to Android's mixer maximum). Extend only the three
# normal mixed-output ports that the saved dumps showed fixed at 48 kHz.
awk '
  /<mixPort[^>]*name="primary output"/ { target="primary" }
  /<mixPort[^>]*name="raw"/             { target="raw" }
  /<mixPort[^>]*name="deep_buffer"/     { target="deep" }
  target != "" && /samplingRates="/ {
      if (sub(/samplingRates="48000"/, "samplingRates=\"48000,96000,192000\"")) {
          changed[target]++
      }
  }
  { print }
  /<\/mixPort>/ { target="" }
  END {
      if (changed["primary"] < 1 || changed["raw"] < 1 || changed["deep"] < 1) {
          print "Required mixer profile not found or not patched" > "/dev/stderr"
          exit 20
      }
  }
' "$ORIGINAL" > "$PATCHED" || die "Could not patch all three mixer profiles; original left untouched"

# Sanity check: exactly the three named mixer areas must now contain the new rate.
for name in 'primary output' raw deep_buffer; do
    grep -q "<mixPort[^>]*name=\"$name\"" "$PATCHED" || die "Patched file is missing mixPort: $name"
done
[ "$(grep -o 'samplingRates="48000,96000,192000"' "$PATCHED" | wc -l | tr -d ' ')" -ge 3 ] || die "Patched rate entries were not found"

log "Prepared runtime XML: $PATCHED"
log "Changed mixer profiles: primary output, raw, deep_buffer"
log "No audio_effects.xml, mixer_paths.xml, libraries, or vendor partition files are modified."

mount -o bind "$PATCHED" "$CONFIG" || die "Bind mount failed. Nothing in /vendor was written."
if ! grep -q 'samplingRates="48000,96000,192000"' "$CONFIG"; then
    umount "$CONFIG" 2>/dev/null
    die "Bind mount verification failed; overlay removed"
fi

log "Temporary policy overlay mounted. Restarting audioserver..."
if ! restart_audio; then
    umount "$CONFIG" 2>/dev/null
    die "audioserver did not come back. Overlay removed; reboot if audio service remains unavailable."
fi

sleep 2
verify

echo
log "TEST IS ACTIVE for this boot/session."
log "Now play a 192 kHz FLAC in an ordinary app (not an exclusive/direct mode)."
log "Then run: su -c 'sh $0 verify'"
log "Expected: the active MIXER output thread should report 192000 Hz."
log "Rollback: su -c 'sh $0 rollback'"
log "Rebooting also removes the bind mount and restores the original vendor policy."

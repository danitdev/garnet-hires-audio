#!/system/bin/sh
# Read-only audio diagnostics for Redmi Note 13 Pro 5G / POCO X6 (garnet).
# Run as root while a 192 kHz FLAC is actively playing through the 3.5 mm jack.

if [ "$(id -u 2>/dev/null)" != "0" ]; then
    echo "ERROR: root is required. Start this script through su."
    exit 1
fi

umask 077
STAMP="$(date +%Y%m%d_%H%M%S 2>/dev/null)"
[ -n "$STAMP" ] || STAMP="unknown_time"
OUT="/sdcard/AudioDiag_${STAMP}"
mkdir -p "$OUT" || exit 1

{
    echo "Collected: $(date 2>/dev/null)"
    echo "UID: $(id)"
    echo "SELinux: $(getenforce 2>/dev/null)"
    for p in \
        ro.product.device \
        ro.product.model \
        ro.product.name \
        ro.build.fingerprint \
        ro.build.version.release \
        ro.build.version.sdk \
        ro.build.version.incremental \
        ro.vendor.build.fingerprint \
        ro.boot.slot_suffix \
        ro.boot.verifiedbootstate \
        ro.boot.flash.locked; do
        echo "$p=$(getprop "$p")"
    done
} > "$OUT/device.txt" 2>&1

getprop | grep -iE '(^\[.*(audio|dolby|misound|build|vendor).*)' > "$OUT/relevant_properties.txt" 2>&1

dumpsys media.audio_flinger > "$OUT/audio_flinger.txt" 2>&1
dumpsys media.audio_policy > "$OUT/audio_policy.txt" 2>&1
dumpsys audio > "$OUT/audio_service.txt" 2>&1

{
    echo '=== Installed for user 0 ==='
    pm list packages --user 0 2>/dev/null | grep -iE 'misound|dolby|audio|poweramp|neutron'
    echo '=== Known packages including uninstalled ==='
    pm list packages -u --user 0 2>/dev/null | grep -iE 'misound|dolby|audio|poweramp|neutron'
} > "$OUT/audio_related_packages.txt"

PATHS="$OUT/config_paths.txt"
find /vendor/etc /odm/etc /system/etc /system_ext/etc /product/etc \
    \( -type f -o -type l \) \
    \( -iname '*audio*policy*.xml' \
       -o -iname 'mixer_paths*.xml' \
       -o -iname 'audio_effects*.xml' \
       -o -iname '*platform_info*.xml' \
       -o -iname 'audio_policy.conf' \
       -o -iname 'audio_io_policy.conf' \) \
    2>/dev/null | sort -u > "$PATHS"

mkdir -p "$OUT/config"
while IFS= read -r f; do
    [ -n "$f" ] || continue
    DEST="$OUT/config$f"
    mkdir -p "$(dirname "$DEST")"
    cp -pL "$f" "$DEST" 2>/dev/null
 done < "$PATHS"

# Hash copied config files to make comparisons easier.
if command -v sha256sum >/dev/null 2>&1; then
    find "$OUT/config" -type f -exec sha256sum {} \; > "$OUT/config_sha256.txt" 2>&1
fi

echo "Diagnostics saved to: $OUT"
echo "No system files were modified."

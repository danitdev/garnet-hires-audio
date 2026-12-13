#!/system/bin/sh
# Test installer for the Poweramp MIUI Hi-Res property persistence module.
# Reversible: remove /data/adb/modules/poweramp_hires and restore 816.
set -u

RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop
KSUD=/data/adb/ksud
[ -x "$KSUD" ] || KSUD=ksud
MOD=/data/adb/modules/poweramp_hires
LOG=/data/local/tmp/poweramp_hires_module.log

mkdir -p "$MOD" || { echo "ERROR: cannot create $MOD"; exit 1; }

cat > "$MOD/module.prop" <<'EOF'
id=poweramp_hires
name=Poweramp MIUI Hi-Res Property
version=1.0
versionCode=1
author=local
description=Sets ro.miui.ui.version.code=11 after boot so Poweramp selects its MIUI Hi-Res direct output path.
EOF

cat > "$MOD/post-fs-data.sh" <<'EOF'
#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop
"$RP" ro.miui.ui.version.code 11
echo "$(date) post-fs-data code=$(getprop ro.miui.ui.version.code)" >> /data/local/tmp/poweramp_hires_module.log
EOF

cat > "$MOD/service.sh" <<'EOF'
#!/system/bin/sh
RP=/data/adb/ksu/bin/resetprop
[ -x "$RP" ] || RP=resetprop
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
  sleep 1
  i=$((i+1))
done
"$RP" ro.miui.ui.version.code 11
am force-stop com.maxmpz.audioplayer 2>/dev/null
echo "$(date) service code=$(getprop ro.miui.ui.version.code)" >> /data/local/tmp/poweramp_hires_module.log
EOF

chmod 755 "$MOD/post-fs-data.sh" "$MOD/service.sh" || exit 1

echo "MODULE_INSTALLED=$MOD"
echo "BEFORE=$(getprop ro.miui.ui.version.code)"
"$RP" ro.miui.ui.version.code 816
echo "RESET=$(getprop ro.miui.ui.version.code)"

"$KSUD" post-fs-data
echo "POST_FS_DATA_RC=$?"
echo "AFTER_POST_FS_DATA=$(getprop ro.miui.ui.version.code)"

"$KSUD" services
echo "SERVICES_RC=$?"
echo "AFTER_SERVICES=$(getprop ro.miui.ui.version.code)"

echo "MODULE_LOG:"
cat "$LOG" 2>/dev/null || true

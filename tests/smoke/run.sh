#!/bin/sh
# Smoke test for the v4-merged v3.3 text script.
# Uses mocks only; does not touch a real device.

set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SCRIPT="$ROOT/scripts/xml/garnet_hires_mixer_temp_root_v3_3.txt"
TMP=$(mktemp -d)
MOCKBIN="$TMP/mockbin"
mkdir -p "$MOCKBIN"

cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT INT TERM HUP

# --- mocks ---------------------------------------------------------------
cat > "$MOCKBIN/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then echo 0; else echo "uid=0(root) gid=0(root)"; fi
EOF

cat > "$MOCKBIN/getenforce" <<'EOF'
#!/bin/sh
echo Enforcing
EOF

cat > "$MOCKBIN/pidof" <<'EOF'
#!/bin/sh
echo 123
EOF

cat > "$MOCKBIN/getprop" <<'EOF'
#!/bin/sh
case "$1" in
  ro.product.model) echo "Redmi Note 13 Pro 5G" ;;
  ro.product.device) echo garnet ;;
  ro.build.fingerprint) echo "Redmi/garnet/garnet:16/AP3A/OS3.0:user/release-keys" ;;
  ro.build.version.release) echo 16 ;;
  ro.build.version.sdk) echo 36 ;;
  *) echo "" ;;
esac
EOF

cat > "$MOCKBIN/dumpsys" <<'EOF'
#!/bin/sh
case "$1" in
  media.audio_flinger|audio_flinger) cat "$MOCK_AF" ;;
  media.audio_policy|audio_policy) cat "$MOCK_AP" ;;
  audio) echo "audio service" ;;
  *) echo "" ;;
esac
EOF

cat > "$MOCKBIN/logcat" <<'EOF'
#!/bin/sh
exit 0
EOF

cat > "$MOCKBIN/pm" <<'EOF'
#!/bin/sh
exit 0
EOF

chmod +x "$MOCKBIN"/*

# --- fixtures ------------------------------------------------------------
cat > "$TMP/policy.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<audioPolicyConfiguration version="7.0">
  <modules>
    <module name="primary" halVersion="3.0">
      <mixPorts>
        <mixPort name="primary output" role="source" flags="AUDIO_OUTPUT_FLAG_PRIMARY">
          <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
                   samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
        </mixPort>
        <mixPort name="raw" role="source" flags="AUDIO_OUTPUT_FLAG_RAW">
          <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
                   samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
        </mixPort>
        <mixPort name="deep_buffer" role="source" flags="AUDIO_OUTPUT_FLAG_DEEP_BUFFER">
          <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
                   samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
        </mixPort>
      </mixPorts>
      <devicePorts>
        <devicePort tagName="Wired Headset" type="AUDIO_DEVICE_OUT_WIRED_HEADSET" role="sink">
          <profile name="" format="AUDIO_FORMAT_PCM_16_BIT"
                   samplingRates="48000" channelMasks="AUDIO_CHANNEL_OUT_STEREO"/>
        </devicePort>
      </devicePorts>
    </module>
  </modules>
</audioPolicyConfiguration>
EOF

cat > "$TMP/af_pass.txt" <<'EOF'
Output thread 0x1 type 0 (MIXER):
  Sample rate: 192000
  Output devices: 00000002 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
  Standby: no
  HAL format: 0x1
  AudioStreamOut: 0x1
EOF

cat > "$TMP/af_notpass.txt" <<'EOF'
Output thread 0x1 type 0 (MIXER):
  Sample rate: 48000
  Output devices: 00000002 (AUDIO_DEVICE_OUT_WIRED_HEADSET)
  Standby: no
EOF

cat > "$TMP/af_inconclusive.txt" <<'EOF'
Output thread 0x1 type 0 (MIXER):
  Sample rate: 192000
  Output devices: 00000002 (AUDIO_DEVICE_OUT_SPEAKER)
  Standby: no
EOF

cat > "$TMP/af_headphone.txt" <<'EOF'
Output thread 0x1 type 0 (MIXER):
  Sample rate: 192000
  Output devices: 00000002 (AUDIO_DEVICE_OUT_WIRED_HEADPHONE)
  Standby: no
EOF

: > "$TMP/mounts"
: > "$TMP/ap.txt"

export PATH="$MOCKBIN:$PATH"
export GARNET_CONFIG="$TMP/policy.xml"
export GARNET_DIAG_ROOT="$TMP/diag"
export GARNET_MOUNTS_FILE="$TMP/mounts"
export MOCK_AP="$TMP/ap.txt"
export MOCK_AF="$TMP/af_pass.txt"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

# --- tests ---------------------------------------------------------------
if sh "$SCRIPT" inspect > "$TMP/inspect.out" 2>&1; then
  if grep -q 'primary output' "$TMP/inspect.out" && grep -q 'Wired Headset' "$TMP/inspect.out"; then
    ok "inspect shows target profiles"
  else
    bad "inspect output missing target profiles"
  fi
else
  bad "inspect exited nonzero"
fi

if sh "$SCRIPT" capture > "$TMP/capture.out" 2>&1; then
  CAP=$(find "$TMP/diag" -maxdepth 1 -type d -name 'GarnetAudioDiag_v3_3_*' | head -n 1)
  if [ -n "$CAP" ] && [ -f "$CAP/audio_flinger.txt" ] && [ -f "$CAP/device_status.txt" ]; then
    ok "capture wrote diagnostics"
  else
    bad "capture did not write expected files"
  fi
else
  bad "capture exited nonzero"
fi

MOCK_AF="$TMP/af_pass.txt" sh "$SCRIPT" verify > "$TMP/verify_pass.out" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q 'RESULT: PASS' "$TMP/verify_pass.out"; then
  ok "verify PASS (headset)"
else
  bad "verify PASS (headset) rc=$RC"
fi

MOCK_AF="$TMP/af_headphone.txt" sh "$SCRIPT" verify > "$TMP/verify_hp.out" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q 'RESULT: PASS' "$TMP/verify_hp.out"; then
  ok "verify PASS (headphone)"
else
  bad "verify PASS (headphone) rc=$RC"
fi

MOCK_AF="$TMP/af_notpass.txt" sh "$SCRIPT" verify > "$TMP/verify_np.out" 2>&1
RC=$?
if [ "$RC" -eq 10 ] && grep -q 'RESULT: NOT PASS' "$TMP/verify_np.out"; then
  ok "verify NOT PASS"
else
  bad "verify NOT PASS rc=$RC"
fi

MOCK_AF="$TMP/af_inconclusive.txt" sh "$SCRIPT" verify > "$TMP/verify_inc.out" 2>&1
RC=$?
if [ "$RC" -eq 11 ] && grep -q 'RESULT: INCONCLUSIVE' "$TMP/verify_inc.out"; then
  ok "verify INCONCLUSIVE"
else
  bad "verify INCONCLUSIVE rc=$RC"
fi

sh "$SCRIPT" install > "$TMP/install.out" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q 'Install is disabled by default' "$TMP/install.out"; then
  ok "install refused by default"
else
  bad "install gate failed rc=$RC"
fi

echo
echo "Smoke tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

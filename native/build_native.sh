#!/bin/sh
# Compiles native/tgnative into pys60/native/tgnative.pyd, and native/rscfix
# into pys60/native/retrotele_rscfix.exe, with a GnuPoc
# Symbian toolchain for S60 3rd Edition FP2 (CodeSourcery GCCE 3.4.3,
# S60 3.2 SDK, PyS60 1.4.5 SDK plugin). SYMBIAN_SDK points at that setup
# (default: ../../symbian-sdk next to the repo).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
S=${SYMBIAN_SDK:-$(cd "$HERE/../.." && pwd)/symbian-sdk}
export EPOCROOT="$S/s60_32/"
export PATH="$S/gnupoc-bin:$S/csl-gcc/bin:$PATH"
cd "$HERE/tgnative/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgnative.pyd"
[ -f "$OUT" ] || { echo "build failed"; exit 1; }
mkdir -p "$HERE/../pys60/native"
cp "$OUT" "$HERE/../pys60/native/tgnative.pyd"
ls -la "$HERE/../pys60/native/tgnative.pyd"

# retrotele_rscfix.exe: run by the installer (see pys60/rscfix/README.md)
cd "$HERE/rscfix/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/retrotele_rscfix.exe"
[ -f "$OUT" ] || { echo "rscfix build failed"; exit 1; }
cp "$OUT" "$HERE/../pys60/native/retrotele_rscfix.exe"
ls -la "$HERE/../pys60/native/retrotele_rscfix.exe"

# tgopus.lib: the Opus codec (fixed point), linked into tgcall.pyd
sh "$HERE/opus/build_opus.sh"

# call7.lib: Telegram call library 7.0.0 (DTLS client, SRTP, JSON signalling, session), linked
# into tgcallaudio.exe together with bearssl.lib (built by ../../retrotls: sh build.sh)
sh "$HERE/call7/build.sh" symbian

# tgcall.pyd: live audio and the Opus benchmark (Settings > Call test)
cd "$HERE/tgcall/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgcall.pyd"
[ -f "$OUT" ] || { echo "tgcall build failed"; exit 1; }
cp "$OUT" "$HERE/../pys60/native/tgcall.pyd"
ls -la "$HERE/../pys60/native/tgcall.pyd"
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgaudiotest.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgaudiotest.exe"
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgvoiptest.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgvoiptest.exe"
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgcallaudio.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgcallaudio.exe"

# tgbtroute.exe: Bluetooth headset / handset routing for calls (started by tgcallaudio.exe)
cd "$HERE/btroute/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgbtroute.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgbtroute.exe"

# tgvprobe.exe: video hardware/codec/camera probe (separate package)
cd "$HERE/vidprobe/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgvprobe.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgvprobe.exe"

# tgvbench.exe: live H.264 benchmark (separate package, RetroTele-videobench.sis)
cd "$HERE/vidbench/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgvbench.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgvbench.exe"

# h264dec.lib: software H.264 decoder for the peer video (FFmpeg 0.6.7 h264, LGPL, see
# native/third_party/ffmpeg-0.6.7/NOTICE), linked into tgvideo.exe; tgh264bench.exe: its benchmark
sh "$HERE/h264dec/build_h264dec.sh"

# tgvideo.exe: video helper (camera -> H.264 encode -> decode -> shared chunk) and
# tgvdisp.pyd: draws its frames into a PyS60 graphics.Image (RetroTele-videomirror.sis)
cd "$HERE/tgvideo/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgvideo.exe"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgvideo.exe"
cd "$HERE/tgvdisp/group"
bldmake bldfiles >/dev/null 2>&1
abld build gcce urel 2>&1 | grep -iE "error" || true
OUT="$EPOCROOT/epoc32/release/gcce/urel/tgvdisp.pyd"
[ -f "$OUT" ] && cp "$OUT" "$HERE/../pys60/native/tgvdisp.pyd"
